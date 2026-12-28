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

import 'package:crypto/crypto.dart' show sha256;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:tom_core_server/tom_core_server.dart'
    show
        TomAuditAction,
        TomAuditOutcome,
        TomBucketBlobStore,
        TomWebSocketConnection,
        tomLog;
import 'package:tom_core_storage/tom_core_storage.dart' show TomStorage;
import 'package:tom_pqc/tom_pqc.dart' show MlKem768X25519;
import 'package:tom_crypto/tom_crypto.dart' show tomConstantTimeBytesEquals;
import 'package:tom_secrets_age/tom_secrets_age.dart';
import 'package:tom_secrets_client/admin.dart' show tomSecretsIdentityWordList;
import 'package:tom_secure_link/tom_secure_link.dart'
    show tomHmacSha256, tomLps;

import '../config.dart' show TomSecretsRelayConfigException;
import 'github_realms.dart';
import 'head_log.dart';
import 'key_wrap.dart';
import 'object_storage.dart';
import 'owner_set.dart';
import 'realm_storage.dart';
import 'secret_store.dart';
import 'server_keys.dart';
import 'store_config.dart';
import 'store_audit.dart';
import 'backup_targets.dart';
import 'store_backup.dart';
import 'store_database.dart';
import 'confidential_releases.dart';
import 'key_service.dart';
import 'store_enrollments.dart';
import 'store_push.dart';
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

/// A client-admin request whose signatures verified
/// ([TomSecretsStoreService.authenticateSigned]).
final class TomSecretsSignedAdminRequest {
  TomSecretsSignedAdminRequest._(
    this.client,
    this.device,
    this.keyId,
    this.body,
  );

  /// The client.
  final String client;

  /// The admin device and the key it signed with.
  final String device;

  /// See [device].
  final String keyId;

  /// The request it signed.
  final Map<String, Object?> body;
}

/// An owner request or cosignature whose signatures verified
/// ([TomSecretsStoreService.authenticateOwner]).
final class TomSecretsOwnerProof {
  TomSecretsOwnerProof._(
    this.signers, {
    this.request,
    this.body,
    this.nonce = '',
    this.time = '',
    this.proposal,
  });

  /// The owner keys whose signatures verified: fingerprint to signature.
  final Map<String, String> signers;

  /// An `owner.request`: the request, its signed body, nonce and time.
  final Map<String, Object?>? request;

  /// See [request].
  final String? body;

  /// See [request].
  final String nonce;

  /// See [request].
  final String time;

  /// An `owner.cosign`: the proposal it signs.
  final String? proposal;
}

/// A store session (protocol.md 6.17).
final class TomSecretsStoreSession {
  TomSecretsStoreSession._({
    required this.token,
    required this.client,
    required this.realm,
    required this.device,
    required this.keyId,
    required this.admin,
    required this.slot,
    required this.expires,
    required this.realmCreated,
    required this.generation,
  });

  /// The session a [token] carries, or null when it is not one this
  /// server made with [key] (protocol.md 6.17: a token is the session's
  /// fields under an HMAC keyed from the server's identity key, so every
  /// instance of the server reads it without a shared table).
  static TomSecretsStoreSession? read(String token, Uint8List key) {
    final dot = token.indexOf('.');
    if (dot <= 0) return null;
    try {
      final body = base64Url.decode(
        base64Url.normalize(token.substring(0, dot)),
      );
      final mac = base64Url.decode(
        base64Url.normalize(token.substring(dot + 1)),
      );
      if (!tomConstantTimeBytesEquals(
        mac,
        tomHmacSha256(key, [..._tokenLabel, ...body]),
      )) {
        return null;
      }
      final j = (jsonDecode(utf8.decode(body)) as Map).cast<String, Object?>();
      return TomSecretsStoreSession._(
        token: token,
        client: j['c']! as String,
        realm: j['r']! as String,
        device: j['d']! as String,
        keyId: j['k']! as String,
        admin: j['a'] == true,
        slot: j['s'] == true,
        expires: DateTime.fromMillisecondsSinceEpoch(
          (j['e']! as num).toInt(),
          isUtc: true,
        ),
        realmCreated: DateTime.fromMillisecondsSinceEpoch(
          (j['rc']! as num).toInt(),
          isUtc: true,
        ),
        generation: (j['g']! as num).toInt(),
      );
    } on Object {
      return null;
    }
  }

  static final List<int> _tokenLabel = utf8.encode('tsm-store-session-v1\n');

  /// The token for a session of these fields, made with [key]; [nonce]
  /// makes two sessions of one device differ.
  static String issue({
    required Uint8List key,
    required String client,
    required String realm,
    required String device,
    required String keyId,
    required bool admin,
    bool slot = false,
    required DateTime expires,
    required DateTime realmCreated,
    required int generation,
    required String nonce,
  }) {
    final body = utf8.encode(
      jsonEncode({
        'c': client,
        'r': realm,
        'd': device,
        'k': keyId,
        'a': admin,
        if (slot) 's': true,
        'e': expires.millisecondsSinceEpoch,
        'rc': realmCreated.millisecondsSinceEpoch,
        'g': generation,
        'n': nonce,
      }),
    );
    final mac = tomHmacSha256(key, [..._tokenLabel, ...body]);
    String b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');
    return '${b64(body)}.${b64(mac)}';
  }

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

  /// Whether the device authenticated with a slot key (a server-mode host's
  /// reading access, protocol.md 6.17): [keyId] is then its `slotKeyId`, and
  /// the session reads only.
  final bool slot;

  /// When it ends.
  final DateTime expires;

  /// The realm's creation and storage generation it was made for: a realm
  /// removed and made again, or moved to another storage, ends it.
  final DateTime realmCreated;

  /// See [realmCreated].
  final int generation;
}

/// Builds the GitHub backend of a realm from its token.
typedef TomSecretsGitHubStorageFactory = TomStorage Function(String token);

/// Checks a realm's GitHub token: answers null when it reaches [repository]
/// and may write there, else the problem (`token_refused`,
/// `token_no_access`, `token_read_only`).
typedef TomSecretsGitHubTokenCheck =
    Future<String?> Function(String token, String repository);

/// The store.
final class TomSecretsStoreService implements TomSecretsBackupSource {
  TomSecretsStoreService._(
    this.config,
    this.keys,
    this.tenancy,
    this.secrets,
    this.directory,
    this._github,
    this._checkToken,
    this._githubClients,
    this._clock,
    this.publicUrl,
    this.objectStore,
    this.proposals,
    this.audit,
  );

  /// Opens the store in [config]'s directory (or [defaultDirectory]): its
  /// keys made at the first start, its tenancy and secret store read.
  static Future<TomSecretsStoreService> open(
    TomSecretsStoreConfig config, {
    required String defaultDirectory,
    required TomSecretsGitHubStorageFactory github,
    required TomSecretsGitHubTokenCheck checkToken,
    TomSecretsGitHubClientFactory? githubClients,
    DateTime Function()? clock,
    String? publicUrl,
    Map<String, String>? environment,
    void Function(String warning)? warn,
    String? auditWriter,
  }) async {
    final directory = config.directory ?? defaultDirectory;
    Directory(directory).createSync(recursive: true);
    await tomSecretsOwnerOnly(directory, directory: true);
    final env = environment ?? Platform.environment;
    final kms = config.kms;
    // K4: the key files are read and written wrapped by the KMS, reached
    // with the server's cloud identity; a KMS that refuses stops the start.
    final keys = await TomSecretsServerKeys.load(
      config.keysDirectoryOf(directory),
      ownerPublicKey: config.ownerPublicKey,
      ownerKeys: config.ownerKeys,
      wrapper: kms == null ? null : TomSecretsKeyWrapper.of(kms, env),
    );
    if (keys.ownerSetNote case final note?) (warn ?? (_) {})(note);
    // The tenancy, the secrets and the nonces: the SQL data source
    // (`database:`, a SQLite file here by default), migrated at each start;
    // what an older server kept in files is taken in once (protocol.md
    // 6.24).
    final TomSecretsStoreDatabase database;
    try {
      database = await TomSecretsStoreDatabase.open(config.database, directory);
    } on Object {
      keys.dispose();
      rethrow;
    }
    final secrets = TomSecretsServerSecretStore.of(keys, database);
    final TomSecretsTenancy tenancy;
    try {
      final migratedSecrets = await TomSecretsServerSecretStore.migrateFile(
        File(p.join(directory, 'secrets.json')),
        database,
      );
      tenancy = await TomSecretsTenancy.open(database);
      final migratedClients = await tenancy.migrateFile(
        File(p.join(directory, 'tenancy.json')),
      );
      if (migratedSecrets > 0 || migratedClients > 0) {
        (warn ?? (_) {})(
          'store: tenancy.json and secrets.json taken into the database '
          '($migratedClients clients, $migratedSecrets secrets); kept as '
          '*.migrated',
        );
      }
      // The owner proposals (K3): an older server's file taken in once, so
      // every instance finds them.
      final migratedProposals = await TomSecretsOwnerProposals(database)
          .migrateFile(
            File(p.join(directory, tomSecretsOwnerProposalsFile)),
            (clock ?? DateTime.now)().toUtc(),
          );
      if (migratedProposals > 0) {
        (warn ?? (_) {})(
          'store: $tomSecretsOwnerProposalsFile taken into the database '
          '($migratedProposals proposals); kept as '
          '$tomSecretsOwnerProposalsFile.migrated',
        );
      }
    } on Object {
      await database.close();
      keys.dispose();
      rethrow;
    }
    final object = config.object;
    // A bucket that is missing or refuses the credentials stops the start
    // with what to do (TomSecretsObjectStorageException).
    final TomBucketBlobStore? objectStore;
    try {
      objectStore = object == null
          ? null
          : await tomSecretsOpenObjectStore(
              object,
              secrets,
              environment: env,
              warn: warn,
            );
    } on Object {
      await database.close();
      keys.dispose();
      rethrow;
    }
    // The audit: tom_core's trail in the store's database, anchors signed
    // with the identity key; an older server's audit.jsonl taken in once.
    final TomSecretsStoreAudit audit;
    try {
      audit = await TomSecretsStoreAudit.open(
        datasource: database.datasource,
        directory: directory,
        identity: keys.identity,
        writer: auditWriter,
        clock: clock,
      );
      final migratedAudit = await audit.migrateFile(
        File(p.join(directory, 'audit.jsonl')),
      );
      if (migratedAudit > 0) {
        (warn ?? (_) {})(
          'store: audit.jsonl taken into the audit trail ($migratedAudit '
          'records); kept as audit.jsonl.migrated',
        );
      }
    } on Object {
      await objectStore?.close();
      await database.close();
      keys.dispose();
      rethrow;
    }
    return TomSecretsStoreService._(
      config,
      keys,
      tenancy,
      secrets,
      directory,
      github,
      checkToken,
      githubClients,
      clock ?? DateTime.now,
      publicUrl,
      objectStore,
      TomSecretsOwnerProposals(database),
      audit,
    );
  }

  /// The audit trail (protocol.md 6.18): invitations, the owner's changes,
  /// the head logs' appends and the blobs fetched.
  final TomSecretsStoreAudit audit;

  /// Closes it: the database closed, the keys wiped.
  Future<void> close() async {
    await push.close();
    await audit.close();
    await objectStore?.close();
    await tenancy.database.close();
    keys.dispose();
  }

  /// The settings.
  final TomSecretsStoreConfig config;

  /// The identity and owner keys.
  final TomSecretsServerKeys keys;

  /// The clients and realms.
  @override
  final TomSecretsTenancy tenancy;

  /// The realms' GitHub tokens (and the object storage's access keys).
  final TomSecretsServerSecretStore secrets;

  /// **[D]** The server's bucket for `object` realms (protocol.md 6.24), or
  /// null without `storage.object`.
  final TomBucketBlobStore? objectStore;

  /// **[D]** The owner requests waiting for signatures (K3, protocol.md
  /// 6.26).
  final TomSecretsOwnerProposals proposals;

  /// The store's directory.
  @override
  final String directory;

  /// The address devices reach the server at (`relay.publicUrl`): the
  /// address of an invitation link. Without it no invitation is made.
  final String? publicUrl;

  final TomSecretsGitHubStorageFactory _github;
  final TomSecretsGitHubTokenCheck _checkToken;

  /// **[D]** The GitHub API clients of the realms' tokens, for what the
  /// storage does not do (a repository's history counted, its head asked
  /// conditionally); null where the server has none.
  final TomSecretsGitHubClientFactory? _githubClients;
  final DateTime Function() _clock;

  /// **[D]** The enrollment requests machines posted (protocol.md 6.27).
  late final TomSecretsStoreEnrollments enrollments =
      TomSecretsStoreEnrollments(
        secrets: secrets,
        tenancy: tenancy,
        clock: _clock,
      );

  /// **[D]** `POST /v1/enroll` from [address]: an enrollment request.
  Future<Map<String, Object?>> enroll(
    Map<String, Object?> body, {
    required String address,
  }) => enrollments.post(body, address: address);

  /// **[D]** The tenant key service (protocol.md 6.33): the clients' own
  /// key-encryption keys, used by workload identities they trust.
  late final TomSecretsKeyService keyService = TomSecretsKeyService(
    secrets: secrets,
    tenancy: tenancy,
    serverId: server,
    clock: _clock,
    awsRegions: config.awsStsRegions,
    awsEndpoints: config.awsStsEndpoints,
    record: (client, realm, fields) =>
        _realmRecord(client, realm, fields, trail: true),
  );

  /// **[D]** The tsm server as a releasing party of confidential servers'
  /// slot keys (protocol.md 6.11): their escrows and the releases.
  late final TomSecretsConfidentialReleases confidentialReleases =
      TomSecretsConfidentialReleases(
        secrets: secrets,
        tenancy: tenancy,
        serverId: server,
        config: config.confidential,
        clock: _clock,
        record: (client, realm, fields) =>
            _realmRecord(client, realm, fields, trail: true),
      );

  /// **[D]** `POST /v1/confidential/challenge`: a single-use challenge for
  /// a confidential server's release request.
  Map<String, Object?> confidentialChallenge() =>
      confidentialReleases.challenge();

  /// **[D]** `POST /v1/confidential/release` from [address]: a confidential
  /// server's release request.
  Future<Map<String, Object?>> confidentialRelease(
    Map<String, Object?> body, {
    required String address,
  }) async {
    await tenancy.refresh();
    return confidentialReleases.release(body, address: address);
  }

  /// **[D]** `POST /v1/keys` from [address]: a key service request of a
  /// principal proving itself with [credential].
  Future<Map<String, Object?>> keyRequest(
    Map<String, Object?> body, {
    required TomSecretsKeyCredential? credential,
    String? requestId,
    String? address,
  }) => keyService.request(
    body,
    credential: credential,
    requestIdHeader: requestId,
    address: address,
  );

  /// **[D]** `POST /v1/enroll/status`: where a request stands.
  Future<Map<String, Object?>> enrollStatus(Map<String, Object?> body) =>
      enrollments.status(body);
  final _random = Random.secure();

  /// The key the session tokens are made with.
  late final Uint8List _sessionKey = keys.identity.derive(
    'tsm-store-session-v1',
  );
  final Map<String, Future<void>> _locks = {};

  /// **[D]** The writes running now ([_locked]), and the backup that holds
  /// new ones back while it takes its snapshot ([withWritesPaused]).
  int _writing = 0;
  Completer<void>? _idle;
  Completer<void>? _paused;

  /// The server identity key's fingerprint, the `server` of every store
  /// object.
  @override
  String get server => keys.identity.fingerprint;

  /// **[D]** The identity key's public half (a backup's
  /// `server/identity.pub`).
  @override
  Uint8List get identityPublicKey => keys.identity.publicKey;

  /// **[D]** The owner keys and threshold (a backup's `server/owner.json`).
  @override
  Map<String, Object?> get owners => {
    'keys': [for (final k in keys.ownerSet.keys) k.toJson()],
    'threshold': keys.ownerSet.threshold,
  };

  /// **[D]** [realm]'s head log and audit as a backup exports them, from
  /// the database.
  @override
  Future<Map<String, Uint8List>> realmLogs(TomSecretsRealmRecord realm) async {
    final log = _log(realm);
    await log.sync();
    final chain = realmAudit(realm.client, realm.id);
    final records = <Map<String, Object?>>[];
    for (var from = 0; ; ) {
      final batch = await chain.since(from);
      if (batch.isEmpty) break;
      records.addAll(batch);
      from = batch.last['seq']! as int;
    }
    final state = await tenancy.database.realmAuditState(chain.key);
    final leaves = await tenancy.database.headLeaves(log.key);
    return {
      if (leaves.isNotEmpty)
        'leaves.json': Uint8List.fromList(
          utf8.encode(jsonEncode({'version': 1, 'leaves': leaves})),
        ),
      if (records.isNotEmpty)
        'audit.jsonl': Uint8List.fromList(
          utf8.encode(records.map((r) => '${jsonEncode(r)}\n').join()),
        ),
      if (state.isNotEmpty)
        'audit.state.json': Uint8List.fromList(utf8.encode(jsonEncode(state))),
    };
  }

  /// **[D]** The storage of [realm] (a backup reads and restores it).
  @override
  TomSecretsRealmStorage storageOf(TomSecretsRealmRecord realm) =>
      _storage(realm);

  /// **[D]** Where `owner.backup.run` writes its exports
  /// (`store.backupDirectory`, default `backups` beside the store's own
  /// folder; protocol.md 6.25).
  String get backupDirectory =>
      config.backupDirectory ?? p.join(p.dirname(directory), 'backups');

  DateTime get _now => _clock().toUtc();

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
    'owners': {
      'keys': [for (final k in keys.ownerSet.keys) k.toJson()],
      'threshold': keys.ownerSet.threshold,
    },
  };

  /// **[D]** The server link key with its statement (protocol.md 6.22).
  Future<({TomSecretsServerLinkKey key, Map<String, Object?> statement})>
  linkKey() => keys.linkKey(config.keysDirectoryOf(directory));

  /// **[D]** `GET /v1/server-key`: the identity key and the link key's
  /// statement.
  Future<Map<String, Object?>> serverKey() async => {
    'op': 'store.serverKey',
    'identity': base64.encode(keys.identity.publicKey),
    'serverKey': (await linkKey()).statement,
  };

  /// The address the store's challenges are signed for: the one the device
  /// reached the server by (protocol.md 6.17, 6.22). Through the outbound
  /// tunnel ([via] `tunnel`) its tunnel address
  /// (`tunnel+https://<relay>/<server>`); through `/v1/e2e` behind a
  /// third-party tunnel (`e2e`) `e2e+` and its public URL; else [origin],
  /// the server's public URL when one is configured, or the address the
  /// request came to.
  String challengeAddress(String origin, {TomSecretsStreamVia? via}) =>
      switch (via) {
        TomSecretsStreamVia.tunnel => config.tunnelAddress(server) ?? origin,
        TomSecretsStreamVia.e2e => 'e2e+$origin',
        null => origin,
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
    final time = _now.toIso8601String().replaceFirst(RegExp(r'\.\d+'), '');
    final clientB64 = base64.encode(client);
    final nonce = base64.encode([
      for (var i = 0; i < 32; i++) _random.nextInt(256),
    ]);
    // In the database, so the auth may come to any instance.
    await tenancy.database.offerNonce(
      'challenge:$nonce|$clientB64',
      _now.add(config.challengeLifetime),
    );
    final message = BytesBuilder()
      ..add(client)
      ..add(base64.decode(nonce))
      ..add(tomLps(time))
      ..add(tomLps(address));
    return {
      'op': 'store.challenged',
      'address': address,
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
  Future<Map<String, Object?>> auth(
    Map<String, Object?> body, {
    String? address,
  }) async {
    try {
      return await _auth(body);
    } on TomSecretsStoreError catch (e) {
      final client = body['client'];
      final realm = body['realm'];
      if (client is String &&
          realm is String &&
          tenancy.realm(client, realm) != null &&
          e.kind == 'denied' &&
          e.reason != 'nonce') {
        await _refused(
          client,
          realm,
          '${body['device']}',
          '${body['keyId'] ?? body['slotKeyId']}',
          'store.auth',
          e,
          address,
        );
      }
      rethrow;
    }
  }

  Future<Map<String, Object?>> _auth(Map<String, Object?> body) async {
    if (body['op'] != 'store.auth') {
      throw _malformed('op', 'a store.auth is expected');
    }
    final nonce = body['nonce'];
    // Single use on every instance: the first to take it removes it. A
    // challenge made for another clientNonce is not found.
    if (nonce is! String ||
        !await tenancy.database.takeNonce(
          'challenge:$nonce|${body['clientNonce']}',
          _now,
        )) {
      throw _denied('nonce', 'the challenge is unknown, used or expired');
    }
    await tenancy.refresh();
    final client = _activeClient(body['client']);
    final realm = _realmOf(client, body['realm']);
    final device = '${body['device']}';
    final slotKeyId = body['slotKeyId'];
    if (slotKeyId is String && body['keyId'] == null) {
      return _slotAuth(client, realm, device, slotKeyId);
    }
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
    final ends = _now.add(config.sessionLifetime);
    final session = TomSecretsStoreSession.read(
      TomSecretsStoreSession.issue(
        key: _sessionKey,
        client: client.id,
        realm: realm.id,
        device: device,
        keyId: keyId,
        admin: admin != null,
        expires: ends,
        realmCreated: realm.created,
        generation: realm.generation,
        nonce: _randomToken(),
      ),
      _sessionKey,
    )!;
    return {
      'op': 'store.session',
      'token': session.token,
      'expires': session.expires.toIso8601String(),
      'access': await _access(realm, session),
    };
  }

  /// A device listed with a slot key only (protocol.md 6.17 step 2): no
  /// signature, since what proves it is the token sealed to its slot key
  /// (`sealedToken`, an `age` file to the slot key's hybrid recipient),
  /// which only that device opens. The session reads only.
  Future<Map<String, Object?>> _slotAuth(
    TomSecretsClientRecord client,
    TomSecretsRealmRecord realm,
    String device,
    String slotKeyId,
  ) async {
    final slotKey = _listedSlotKey(realm, device, slotKeyId);
    if (slotKey == null) {
      throw _denied('not_listed', 'this device is not listed in this realm');
    }
    final ends = _now.add(config.sessionLifetime);
    final session = TomSecretsStoreSession.read(
      TomSecretsStoreSession.issue(
        key: _sessionKey,
        client: client.id,
        realm: realm.id,
        device: device,
        keyId: slotKeyId,
        admin: false,
        slot: true,
        expires: ends,
        realmCreated: realm.created,
        generation: realm.generation,
        nonce: _randomToken(),
      ),
      _sessionKey,
    )!;
    final sealed = await tomSecretsAgeEncrypt(utf8.encode(session.token), [
      TomSecretsAgeRecipient.hybrid(slotKey),
    ]);
    return {
      'op': 'store.session',
      'sealedToken': base64.encode(sealed),
      'expires': session.expires.toIso8601String(),
      'access': await _access(realm, session),
    };
  }

  /// The session [token] names, checked to be alive and its client served.
  /// The tenancy is read again first when another instance changed it.
  Future<TomSecretsStoreSession> session(
    String? token, {
    String? address,
    String? op,
  }) async {
    await tenancy.refresh();
    final s = token == null
        ? null
        : TomSecretsStoreSession.read(token, _sessionKey);
    try {
      return await _session(s);
    } on TomSecretsStoreError catch (e) {
      // A session of a device the lists no longer name: a revoked device
      // still trying (the approvers' alert).
      if (s != null &&
          e.reason == 'not_listed' &&
          tenancy.realm(s.client, s.realm) != null) {
        await _refused(
          s.client,
          s.realm,
          s.device,
          s.keyId,
          op ?? 'store.session',
          e,
          address,
        );
      }
      rethrow;
    }
  }

  Future<TomSecretsStoreSession> _session(TomSecretsStoreSession? s) async {
    if (s == null || s.expires.isBefore(_now)) {
      throw const TomSecretsStoreError(
        401,
        'denied',
        'no session: ask for a challenge and authenticate',
        reason: 'session',
      );
    }
    _activeClient(s.client);
    final realm = tenancy.realm(s.client, s.realm);
    if (realm == null ||
        realm.created.millisecondsSinceEpoch !=
            s.realmCreated.millisecondsSinceEpoch ||
        realm.generation != s.generation) {
      throw _noRealm;
    }
    // A device the lists no longer name has its sessions end at once.
    if (s.slot
        ? _listedSlotKey(realm, s.device, s.keyId) == null
        : !s.admin && !_listedAnywhere(realm, s.device, s.keyId)) {
      throw _denied('not_listed', 'this device is no longer listed');
    }
    if (s.admin &&
        _adminKey(tenancy.clients[s.client]!, s.device, s.keyId) == null) {
      throw _denied('not_listed', 'this device is no longer a client admin');
    }
    return s;
  }

  /// Whether [s]'s device is still listed in its realm (its client served,
  /// the realm the one it signed in to).
  bool _stillListed(TomSecretsStoreSession s) {
    final client = tenancy.clients[s.client];
    if (client == null || client.state != TomSecretsClientState.active) {
      return false;
    }
    final realm = tenancy.realm(s.client, s.realm);
    if (realm == null ||
        realm.created.millisecondsSinceEpoch !=
            s.realmCreated.millisecondsSinceEpoch ||
        realm.generation != s.generation) {
      return false;
    }
    if (s.slot) return _listedSlotKey(realm, s.device, s.keyId) != null;
    if (s.admin) return _adminKey(client, s.device, s.keyId) != null;
    return _listedAnywhere(realm, s.device, s.keyId);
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
    String keyId, {
    bool slot = false,
  }) {
    final list = realm.deviceLists[vault];
    if (list == null) return null;
    for (final e in (list['devices'] as List? ?? const [])) {
      if (e is Map &&
          e['device'] == device &&
          e[slot ? 'slotKeyId' : 'approverKeyId'] == keyId) {
        return e.cast<String, Object?>();
      }
    }
    return null;
  }

  /// The slot key (an X-Wing public key) a device list of [realm] names for
  /// [device] under [slotKeyId], or null: an entry whose `slotKey` is no
  /// X-Wing key, or whose id is not that key's (the first 8 bytes of its
  /// SHA-256, 6.6), names none.
  Uint8List? _listedSlotKey(
    TomSecretsRealmRecord realm,
    String device,
    String slotKeyId,
  ) {
    for (final vault in realm.deviceLists.keys) {
      final e = _entry(realm, vault, device, slotKeyId, slot: true);
      final key = e == null ? null : _slotKeyOf(e['slotKey'], slotKeyId);
      if (key != null) return key;
    }
    return null;
  }

  static Uint8List? _slotKeyOf(Object? base64Key, String slotKeyId) {
    if (base64Key is! String) return null;
    try {
      final key = base64.decode(base64Key);
      if (key.length != MlKem768X25519.publicKeyLength) return null;
      final id = sha256.convert(key).bytes.sublist(0, 8);
      final hex = [
        for (final b in id) b.toRadixString(16).padLeft(2, '0'),
      ].join();
      return hex == slotKeyId ? key : null;
    } on FormatException {
      return null;
    }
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
    String path,
  ) {
    // A file beside a vault is read and written under the vault's device
    // list (protocol.md 6.17).
    final vault = tomSecretsBesideOwner(path) ?? path;
    // A slot-key session reads what its entries list, whatever their
    // access says (protocol.md 6.17: a server-mode host's reading access).
    if (s.slot) {
      return _entry(realm, vault, s.device, s.keyId, slot: true) == null
          ? null
          : 'read';
    }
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
        TomSecretsStorageKind.object => TomSecretsObjectRealmStorage(
          objectStore ??
              (throw const TomSecretsStoreError(
                503,
                'unavailable',
                'this server keeps no object storage (storage.object)',
                reason: 'storage',
              )),
          realm.client,
          realm.id,
          clock: _clock,
        ),
      };

  Future<T> _locked<T>(
    String key,
    Future<T> Function() body, {
    bool gated = true,
  }) {
    final before = _locks[key] ?? Future<void>.value();
    // An invitation's redemption writes no realm file and waits for people
    // (its tenancy changes wait for a backup under the tenancy's lock).
    final result = before.then((_) => gated ? _gated(body) : body());
    _locks[key] = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// Runs the write [body] once no backup holds writes back, counted while
  /// it runs.
  Future<T> _gated<T>(Future<T> Function() body) async {
    for (var paused = _paused; paused != null; paused = _paused) {
      await paused.future;
    }
    _writing++;
    try {
      return await body();
    } finally {
      if (--_writing == 0) {
        _idle?.complete();
        _idle = null;
      }
    }
  }

  /// **[D]** Runs [body] with this instance's writes held back (a backup's
  /// snapshot, protocol.md 6.25): new realm writes wait, the running ones
  /// end first, and the tenancy is held under its lock (no client, realm or
  /// list changes on any instance) with its newest rows read.
  Future<T> withWritesPaused<T>(Future<T> Function() body) async {
    for (var paused = _paused; paused != null; paused = _paused) {
      await paused.future;
    }
    final pause = _paused = Completer<void>();
    try {
      if (_writing > 0) {
        final idle = _idle = Completer<void>();
        await idle.future;
      }
      return await tenancy.database.locked(() async {
        await tenancy.refresh();
        return body();
      });
    } finally {
      _paused = null;
      pause.complete();
    }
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

  /// **[D]** How many distinct devices the device lists of [client]'s realms
  /// name (the owner's usage, never their keys).
  int _clientDevices(TomSecretsClientRecord client) => {
    for (final r in tenancy.realmsOf(client.id))
      for (final list in r.deviceLists.values)
        for (final d in (list['devices'] as List? ?? const []))
          if (d is Map && d['device'] is String) d['device'] as String,
  }.length;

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
    Uint8List bytes, {
    String? address,
  }) async {
    try {
      await _putBlob(s, client, realm, blob, bytes);
    } on TomSecretsStoreError catch (e) {
      await _refused(
        s.client,
        s.realm,
        s.device,
        s.keyId,
        'store.put',
        e,
        address,
      );
      rethrow;
    }
  }

  Future<void> _putBlob(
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
    if (record.storage == TomSecretsStorageKind.object) {
      // In the bucket, where every instance finds it for the write.
      await (_storage(record) as TomSecretsObjectRealmStorage).upload(
        blob,
        bytes,
      );
      _objectUploads['${s.client}/${s.realm}'] = _now;
      return;
    }
    final file = File(_uploadPath(s, blob));
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes, flush: true);
  }

  /// The object realms this instance took uploads for (`<client>/<realm>`),
  /// with the last one's time: cleaned up until their grace has passed.
  final Map<String, DateTime> _objectUploads = {};

  /// `GET /v1/store/blobs/<client>/<realm>/<blob>`.
  Future<Uint8List> getBlob(
    TomSecretsStoreSession s,
    String client,
    String realm,
    String blob, {
    String? address,
  }) async {
    try {
      return await _getBlob(s, client, realm, blob, address);
    } on TomSecretsStoreError catch (e) {
      await _refused(
        s.client,
        s.realm,
        s.device,
        s.keyId,
        'store.get',
        e,
        address,
      );
      rethrow;
    }
  }

  Future<Uint8List> _getBlob(
    TomSecretsStoreSession s,
    String client,
    String realm,
    String blob,
    String? address,
  ) async {
    _sameRealm(s, client, realm);
    final record = tenancy.realm(s.client, s.realm)!;
    final storage = _storage(record);
    for (final vault in await storage.vaults()) {
      if (_accessTo(record, s, vault) == null) continue;
      final index = await storage.index(vault);
      final version = index?.versions
          .where((v) => v['blob'] == blob)
          .firstOrNull;
      if (version == null) continue;
      final bytes = await storage.blob(vault, blob);
      if (bytes != null) {
        await audit.record(
          target: TomSecretsAuditTargets.blob,
          key: '${s.client}/${s.realm}/$blob',
          event: 'fetched',
          action: TomAuditAction.read,
          actor: '${s.device}/${s.keyId}',
          tenant: s.client,
          details: {
            'vault': vault,
            'size': bytes.length,
            if (version['version'] != null) 'version': '${version['version']}',
            'address': ?address,
          },
        );
        await _realmRecord(s.client, s.realm, {
          'event': TomSecretsStoreAuditEvents.fetched,
          'device': s.device,
          'keyId': s.keyId,
          'vault': vault,
          if (version['version'] != null) 'version': '${version['version']}',
          'size': bytes.length,
          'address': address,
        }, trail: false);
        return bytes;
      }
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
  /// `store.signed` request) from [address]; recorded in the realm's audit
  /// and told to the realm's subscribers.
  Future<Map<String, Object?>> op(
    TomSecretsStoreSession? s,
    Map<String, Object?> body, {
    TomSecretsSignedAdminRequest? signed,
    String? address,
  }) async {
    final name = '${body['op']}';
    final before = s == null ? null : _listsBefore(s, body);
    try {
      final answer = await _op(s, body, signed: signed);
      if (s != null) {
        await _afterOp(s, name, body, answer, before, address);
      } else if (signed != null &&
          name == 'store.signed' &&
          signed.body['op'] == 'store.realm.remove') {
        await push.raise({
          'kind': 'devices',
          'client': signed.client,
          'realm': '${signed.body['realm']}',
        });
      }
      return answer;
    } on TomSecretsStoreError catch (e) {
      if (s != null) {
        await _refused(
          s.client,
          s.realm,
          s.device,
          s.keyId,
          name,
          e,
          address,
          vault: body['vault'],
        );
      }
      rethrow;
    }
  }

  Future<Map<String, Object?>> _op(
    TomSecretsStoreSession? s,
    Map<String, Object?> body, {
    TomSecretsSignedAdminRequest? signed,
  }) async {
    final op = body['op'];
    if (op == 'store.signed') {
      return signedRequest(signed ?? await authenticateSigned(body));
    }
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
      'store.log.proof' => _logProof(realm, body),
      'store.heads.put' => _locked(
        '${s.client}/${s.realm}',
        () => _putHeads(s, realm, body),
      ),
      'store.devices' => _devices(s, realm, body),
      'store.devices.set' => _setDevices(s, realm, body),
      'store.admins.set' => _setAdmins(s, body),
      'store.audit' => _auditBatch(s, realm, body),
      'store.audit.ack' => _auditAck(s, realm, body),
      'store.enrollments' => _adminOnly(s, () => enrollments.list(s.client)),
      'store.enroll.answer' => _adminOnly(
        s,
        () => enrollments.answer(s.client, body),
      ),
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
      if (head == null) continue;
      final json = _headJson(head, vault);
      if (head['outside'] == true &&
          realm.mode == TomSecretsRealmMode.serverOnly &&
          !realm.knownOutside.contains(head['blob'])) {
        // A commit the server did not make while only the server may
        // write: served marked until a signed write follows (6.20).
        json['alert'] = 'outside_write';
        await _noteOutsideWrite(realm, vault, '${head['blob']}');
      }
      heads.add(json);
    }
    return {
      'op': 'store.heads',
      'heads': heads,
      'sth': await _treeHead(realm),
      'mode': realm.mode.name,
      if (realm.parallelAccess) 'parallel': true,
    };
  }

  // --- the head log (protocol.md 6.21) -------------------------------------

  final Map<String, TomSecretsRealmHeadLog> _logs = {};

  TomSecretsRealmHeadLog _log(TomSecretsRealmRecord realm) => _logs.putIfAbsent(
    '${realm.client}/${realm.id}',
    () => TomSecretsRealmHeadLog(
      tenancy.database,
      directory,
      realm.client,
      realm.id,
    ),
  );

  Future<Map<String, Object?>> _treeHead(TomSecretsRealmRecord realm) =>
      _log(realm).treeHead(keys.identity, server, _now);

  /// Appends [leaf] to [realm]'s head log unless it holds it, and records
  /// the append with the tree head the log then signs in the audit trail.
  Future<void> _appendLeaf(
    TomSecretsRealmRecord realm,
    String leaf, {
    required String event,
    required String actor,
    required String vault,
  }) async {
    if (!await _log(realm).append(leaf)) return;
    await audit.record(
      target: TomSecretsAuditTargets.headLog,
      key: '${realm.client}/${realm.id}',
      event: event,
      action: TomAuditAction.create,
      actor: actor,
      tenant: realm.client,
      details: {'vault': vault, 'leaf': leaf, 'sth': await _treeHead(realm)},
    );
  }

  /// `store.log.proof {from?, to?, leaves?}`: the consistency proof from
  /// `from` leaves to `to` (default the log's size) and the audit path of
  /// each of `leaves` (hex leaf hashes) in the tree of `to` leaves; a leaf
  /// the log does not hold has none.
  Future<Map<String, Object?>> _logProof(
    TomSecretsRealmRecord realm,
    Map<String, Object?> body,
  ) async {
    final log = _log(realm);
    // The log as every instance appended to it.
    await log.sync();
    final to = body['to'] is int ? body['to']! as int : log.size;
    final from = body['from'] is int ? body['from']! as int : 0;
    if (to < 0 || to > log.size || from < 0 || from > to) {
      throw _malformed('size', 'from and to within the log, from <= to');
    }
    return {
      'op': 'store.log',
      'sth': await _treeHead(realm),
      'consistency': log.consistency(from, to),
      'inclusion': [
        for (final leaf in (body['leaves'] as List? ?? const []))
          ?log.inclusion('$leaf', to),
      ],
    };
  }

  /// `store.heads.put {heads[]}`: signed heads devices of the realm took
  /// (gossip, protocol.md 6.21), each checked (this server, this realm, a
  /// device of the realm, its signatures) and appended to the head log;
  /// answered with the log's tree head and their audit paths.
  Future<Map<String, Object?>> _putHeads(
    TomSecretsStoreSession s,
    TomSecretsRealmRecord realm,
    Map<String, Object?> body,
  ) async {
    final heads = body['heads'];
    if (heads is! List || heads.length > 256) {
      throw _malformed('heads', 'at most 256 signed heads');
    }
    final log = _log(realm);
    final leaves = <String>[];
    for (final h in heads) {
      if (h is! Map) throw _malformed('heads', 'signed heads');
      final head = h.cast<String, Object?>();
      if (head['server'] != server ||
          head['client'] != realm.client ||
          head['realm'] != realm.id ||
          head['vault'] is! String ||
          !tomSecretsIsVaultPath(head['vault']! as String)) {
        throw _malformed('heads', 'a head of another server or realm');
      }
      final device = '${head['device']}';
      final keyId = _keyIdOf(head);
      final key = keyId == null
          ? null
          : _listedKey(realm, device, keyId) ??
                _adminKey(tenancy.clients[realm.client]!, device, keyId);
      if (key == null ||
          !await tomSecretsStoreSignedBy(
            TomSecretsStoreLabels.head,
            head,
            key,
          )) {
        throw _denied('bad_signature', 'a head does not verify');
      }
      final leaf = tomSecretsHeadLeaf(head);
      await _appendLeaf(
        realm,
        leaf,
        event: 'head',
        actor: '$device/$keyId',
        vault: head['vault']! as String,
      );
      leaves.add(leaf);
    }
    return {
      'op': 'store.log',
      'sth': await _treeHead(realm),
      'consistency': <String>[],
      'inclusion': [for (final l in leaves) ?log.inclusion(l, log.size)],
    };
  }

  /// The key id a signed object's signatures name, or null.
  static String? _keyIdOf(Map<String, Object?> object) {
    final sigs = object['signatures'];
    if (sigs is Map && sigs['keyId'] is String) return sigs['keyId']! as String;
    if (sigs is List) {
      for (final s in sigs) {
        if (s is Map && s['keyId'] is String) return s['keyId']! as String;
      }
    }
    return null;
  }

  /// **[D]** Remembers an outside write of [blob] to [vault] in the
  /// server-only [realm], once per blob (protocol.md 6.20).
  Future<void> _noteOutsideWrite(
    TomSecretsRealmRecord realm,
    String vault,
    String blob,
  ) async {
    if (realm.outsideWrites.any(
      (w) => w['vault'] == vault && w['blob'] == blob,
    )) {
      return;
    }
    final seen = _now.toIso8601String();
    await tenancy.change(() {
      realm.outsideWrites.add({'vault': vault, 'blob': blob, 'seen': seen});
      while (realm.outsideWrites.length >
          TomSecretsRealmRecord.maxOutsideWrites) {
        realm.outsideWrites.removeAt(0);
      }
    });
    // Every client admin's device is told at once (`store_alert`).
    await _realmRecord(realm.client, realm.id, {
      'event': 'outside_write',
      'vault': vault,
    });
    await push.raise({
      'kind': 'alert',
      'alert': 'outside_write',
      'client': realm.client,
      'realm': realm.id,
      'vault': vault,
      'blob': blob,
      'seen': seen,
    });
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
    if (realm.mode == TomSecretsRealmMode.migrating) {
      throw const TomSecretsStoreError(
        503,
        'unavailable',
        'the realm is moving to another storage kind: write again later',
        reason: 'migrating',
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
    // The files beside a vault are not vaults of the quota.
    if (index == null &&
        tomSecretsBesideOwner(vault) == null &&
        (await storage.vaults())
                .where((v) => tomSecretsBesideOwner(v) == null)
                .length >=
            client.policy.maxVaults) {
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
    try {
      await storage.write(
        TomSecretsVaultIndex(vault, [
          record,
          ...?index?.versions.where((v) => v['outside'] != true),
        ]),
        bytes,
        realm.storage == TomSecretsStorageKind.github ? 1 << 30 : _keep(client),
      );
    } on TomSecretsRealmWriteConflict {
      // Another server instance wrote the vault since its index was read
      // (object storage's conditional write, protocol.md 6.24).
      throw _denied('stale_base', 'the vault moved on: fetch and merge');
    }
    if (upload.existsSync()) upload.deleteSync();
    // The write record is its writer's signed head of the version it
    // wrote: into the head log (protocol.md 6.21).
    await _appendLeaf(
      realm,
      tomSecretsHeadLeaf({
        ...record,
        'server': server,
        'client': s.client,
        'realm': s.realm,
        'vault': vault,
      }),
      event: 'write',
      actor: '${s.device}/${s.keyId}',
      vault: vault,
    );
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
    final owner = tomSecretsBesideOwner(vault) ?? vault;
    final entry = s.slot ? null : _entry(realm, owner, s.device, s.keyId);
    final approver = entry != null
        ? entry['role'] == 'approver' && entry['access'] == 'write'
        : s.admin && !realm.deviceLists.containsKey(owner);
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
    try {
      await storage.delete(vault);
    } on UnsupportedError catch (e) {
      throw TomSecretsStoreError(
        400,
        'unsupported',
        '${e.message}',
        reason: 'adopted',
      );
    }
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
    if (tomSecretsBesideOwner(vault) != null) {
      throw _malformed(
        'vault',
        'a file beside a vault has the vault\'s device list',
      );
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

  Future<void> _checkRequestTime(Object? nonce, Object? time) async {
    final at = time is String ? DateTime.tryParse(time) : null;
    if (nonce is! String || nonce.isEmpty || at == null) {
      throw _malformed('request', 'nonce and time are expected');
    }
    if (at.difference(_now).abs() > config.requestClockSkew) {
      throw _denied('time', 'the request\'s time is not the server\'s');
    }
    // Single use on every instance: the first to take it records it.
    if (!await tenancy.database.useNonce(
      'request:$nonce',
      _now.add(config.requestClockSkew * 2),
    )) {
      throw _denied('nonce', 'the request\'s nonce was used');
    }
  }

  /// Verifies the signed client-admin request [envelope]
  /// (`store.signed`, protocol.md 6.18): the device a current admin of its
  /// client, the time within the skew, the nonce not used (taken here, on
  /// every instance), the signatures. Throws [TomSecretsStoreError] as the
  /// protocol answers a refusal. [signedRequest] then runs it.
  Future<TomSecretsSignedAdminRequest> authenticateSigned(
    Map<String, Object?> envelope,
  ) async {
    await tenancy.refresh();
    final client = _activeClient(envelope['client']);
    final key = _adminKey(
      client,
      '${envelope['device']}',
      '${envelope['keyId']}',
    );
    if (key == null) {
      throw _denied('not_listed', 'this device is not a client admin');
    }
    await _checkRequestTime(envelope['nonce'], envelope['time']);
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
    return TomSecretsSignedAdminRequest._(
      client.id,
      '${envelope['device']}',
      '${envelope['keyId']}',
      body,
    );
  }

  /// Runs the client-admin request [request] [authenticateSigned] verified.
  Future<Map<String, Object?>> signedRequest(
    TomSecretsSignedAdminRequest request,
  ) async {
    await tenancy.refresh();
    final client = _activeClient(request.client);
    final body = request.body;
    return switch (body['op']) {
      'store.realms' => _realmList(client),
      'store.realm.create' => _createRealm(client, body),
      'store.realm.remove' => _removeRealm(client, body),
      'store.realm.adopt' => _adoptRealm(client, body),
      'store.realm.serverOnly' => _serverOnly(client, body),
      'store.realm.migrate' => _migrateRealm(client, body),
      final String op when op.startsWith('confidential.') =>
        confidentialReleases.admin(
          client.id,
          request.device,
          request.keyId,
          body,
        ),
      final String op when op.startsWith('key.') => keyService.admin(
        client.id,
        request.device,
        request.keyId,
        body,
      ),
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
    // [D] The client's policy, so a device shows its limits (`1 of 3
    // realms used`) before it asks.
    'policy': client.policy.toJson(),
    'realms': [
      for (final r in tenancy.realmsOf(client.id))
        {
          'realm': r.id,
          'storage': r.storage.name,
          'mode': r.mode.name,
          'vaults': (await _storage(r).vaults()).length,
          'bytes': await _storage(r).bytes(),
          'repository': ?r.repository,
          if (r.parallelAccess) 'parallel': true,
          if (r.adopted != null) 'adopted': r.adopted!.toIso8601String(),
          if (r.outsideWrites.isNotEmpty) 'outsideWrites': r.outsideWrites,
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
    if (kind == null) throw _malformed('storage', 'local, github or object');
    if (!client.policy.storageKinds.contains(kind)) {
      throw _denied('policy', 'the policy does not allow ${kind.name} storage');
    }
    if (kind == TomSecretsStorageKind.object && objectStore == null) {
      throw _denied(
        'policy',
        'this server keeps no object storage (storage.object)',
      );
    }
    if (tenancy.realm(client.id, id) != null) {
      throw _denied('exists', 'the realm $id exists');
    }
    if (tenancy.realmsOf(client.id).length >= client.policy.maxRealms) {
      throw _denied('policy', 'at most ${client.policy.maxRealms} realms');
    }
    String? repository;
    if (kind == TomSecretsStorageKind.github) {
      repository = await _checkedRepository(body);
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
    } else if (kind == TomSecretsStorageKind.local) {
      final dir = Directory(_realmDirectory(client.id, id))
        ..createSync(recursive: true);
      await tomSecretsOwnerOnly(dir.path, directory: true);
    }
    await tenancy.change(() => tenancy.realms['${client.id}/$id'] = realm);
    return _realmList(client);
  }

  /// **[D]** The repository `owner/name[/folder]` of [body] after its
  /// token was checked: it sees the repository and may write there, shown
  /// by a short-lived branch (protocol.md 6.20); refused `malformed`,
  /// reason `token`, with the problem.
  Future<String> _checkedRepository(Map<String, Object?> body) async {
    final repository = body['repository'];
    final token = body['token'];
    if (repository is! String ||
        !RegExp(
          r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*$',
        ).hasMatch(repository) ||
        repository.split('/').any((s) => s == '.' || s == '..') ||
        token is! String ||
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
    return repository;
  }

  /// **[D]** `store.realm.adopt` (protocol.md 6.20): an existing
  /// direct-access realm's repository registered as a `github` realm,
  /// nothing copied. The token is checked, the current heads are read
  /// (the files' hashes, never their content), and the device lists the
  /// client admins signed for its vaults are taken. Answers the realm list
  /// and the heads found.
  Future<Map<String, Object?>> _adoptRealm(
    TomSecretsClientRecord client,
    Map<String, Object?> body,
  ) async {
    final id = body['realm'];
    if (id is! String || !tomSecretsStoreIdPattern.hasMatch(id)) {
      throw _malformed('realm', 'a realm id: [a-z0-9][a-z0-9-]{2,31}');
    }
    if (!client.policy.storageKinds.contains(TomSecretsStorageKind.github)) {
      throw _denied('policy', 'the policy does not allow github storage');
    }
    if (tenancy.realm(client.id, id) != null) {
      throw _denied('exists', 'the realm $id exists');
    }
    if (tenancy.realmsOf(client.id).length >= client.policy.maxRealms) {
      throw _denied('policy', 'at most ${client.policy.maxRealms} realms');
    }
    final repository = await _checkedRepository(body);
    final token = body['token']! as String;
    final realm = TomSecretsRealmRecord(
      client: client.id,
      id: id,
      storage: TomSecretsStorageKind.github,
      repository: repository,
      created: _now,
      root: true,
      adopted: _now,
    );
    final lists = switch (body['devices']) {
      final List<Object?> l => l,
      final Map<Object?, Object?> m => [m],
      null => const <Object?>[],
      _ => throw _malformed('devices', 'device lists'),
    };
    for (final list in lists) {
      await _checkDeviceList(client, realm, list);
      final l = (list! as Map).cast<String, Object?>();
      realm.deviceLists[l['vault']! as String] = l;
    }
    final storage = TomSecretsGitHubRealmStorage(
      _github(token),
      repository,
      root: true,
      known: () => realm.deviceLists.keys,
    );
    final heads = <Map<String, Object?>>[];
    for (final vault in await storage.vaults()) {
      final head = (await storage.index(vault))?.head;
      if (head != null) heads.add(_headJson(head, vault));
    }
    if (heads.isEmpty) {
      throw _denied(
        'empty',
        'the repository holds no vault (.kdbx or .kdbx.tsmx file) to adopt',
      );
    }
    await secrets.write(realm.tokenHandle, token);
    await tenancy.change(() => tenancy.realms['${client.id}/$id'] = realm);
    return {...await _realmList(client), 'heads': heads};
  }

  /// **[D]** `store.realm.serverOnly` (protocol.md 6.20): parallel access
  /// to a `github` realm ended (or allowed again).
  Future<Map<String, Object?>> _serverOnly(
    TomSecretsClientRecord client,
    Map<String, Object?> body,
  ) async {
    final realm = _realmOf(client, body['realm']);
    if (realm.storage != TomSecretsStorageKind.github) {
      throw _malformed('realm', 'only a github realm has parallel access');
    }
    if (body['on'] is! bool) throw _malformed('on', 'true or false');
    if (realm.mode == TomSecretsRealmMode.migrating) {
      throw const TomSecretsStoreError(
        503,
        'unavailable',
        'the realm is moving to another storage kind',
        reason: 'migrating',
      );
    }
    // The devices' last direct saves are where server-only starts from.
    final known = <String>{};
    if (body['on'] == true) {
      final storage = _storage(realm);
      for (final vault in await storage.vaults()) {
        final head = (await storage.index(vault))?.head;
        if (head != null && head['outside'] == true) {
          known.add('${head['blob']}');
        }
      }
    }
    await tenancy.change(() {
      realm.mode = body['on'] == true
          ? TomSecretsRealmMode.serverOnly
          : TomSecretsRealmMode.direct;
      realm.outsideWrites.clear();
      realm.knownOutside
        ..clear()
        ..addAll(known);
    });
    return _realmList(client);
  }

  /// **[D]** What moving [realm] to another storage kind leaves behind:
  /// `{storage, commits}` for a `github` realm (its history stays in the
  /// repository, unused; `commits` null when it could not be counted),
  /// `{storage, versions}` for a directory (the kept versions older than
  /// each vault's head).
  Future<Map<String, Object?>> _migrationLoss(
    TomSecretsRealmRecord realm,
  ) async {
    final storage = _storage(realm);
    if (realm.storage == TomSecretsStorageKind.github) {
      final token = await secrets.read(realm.tokenHandle);
      final clients = _githubClients;
      final commits = token == null || clients == null
          ? null
          : await tomSecretsGitHubCommitCount(
              clients(token),
              realm.repository!,
            );
      return {'storage': 'github', 'commits': commits};
    }
    var older = 0;
    for (final vault in await storage.vaults()) {
      final versions = (await storage.index(vault))?.versions.length ?? 0;
      if (versions > 1) older += versions - 1;
    }
    return {'storage': realm.storage.name, 'versions': older};
  }

  /// **[D]** `store.realm.migrate` (protocol.md 6.20): a realm moved
  /// between `github` and `local`. With `dryRun` it answers only what
  /// would be left behind (`store.migration`). Otherwise the realm is
  /// marked `migrating` (writes refused, reads from the old storage), each
  /// vault's head copied with its write record (an outside write flagged
  /// as it was), the realm switched to the new storage, the mark ended.
  /// The old storage is left as it was: the repository untouched, a
  /// directory kept under `removed/` until the owner purges it.
  Future<Map<String, Object?>> _migrateRealm(
    TomSecretsClientRecord client,
    Map<String, Object?> body,
  ) async {
    final realm = _realmOf(client, body['realm']);
    final to = TomSecretsStorageKind.values
        .where(
          (k) =>
              k.name == body['storage'] &&
              (k == TomSecretsStorageKind.github ||
                  k == TomSecretsStorageKind.local),
        )
        .firstOrNull;
    if (to == null) throw _malformed('storage', 'github or local');
    if (realm.storage != TomSecretsStorageKind.github &&
        realm.storage != TomSecretsStorageKind.local) {
      throw _malformed('realm', 'only a github or local realm migrates');
    }
    if (to == realm.storage) {
      throw _malformed('storage', 'the realm is in ${to.name} storage already');
    }
    if (!client.policy.storageKinds.contains(to)) {
      throw _denied('policy', 'the policy does not allow ${to.name} storage');
    }
    if (realm.mode == TomSecretsRealmMode.migrating) {
      throw const TomSecretsStoreError(
        503,
        'unavailable',
        'the realm is already moving',
        reason: 'migrating',
      );
    }
    final repository = to == TomSecretsStorageKind.github
        ? await _checkedRepository(body)
        : null;
    final from = _storage(realm);
    final vaults = await from.vaults();
    final loss = await _migrationLoss(realm);
    final answer = <String, Object?>{
      'op': 'store.migration',
      'realm': realm.id,
      'from': realm.storage.name,
      'to': to.name,
      'vaults': vaults.length,
      'loss': loss,
    };
    if (body['dryRun'] == true) return answer;
    return _locked('${client.id}/${realm.id}', () async {
      final before = realm.mode;
      await tenancy.change(() => realm.mode = TomSecretsRealmMode.migrating);
      final moved = realm.movedTo(to, repository: repository);
      try {
        if (to == TomSecretsStorageKind.github) {
          await secrets.write(moved.tokenHandle, body['token']! as String);
        } else {
          final dir = Directory(_realmDirectory(client.id, realm.id));
          if (dir.existsSync()) _setAside(client.id, realm.id, dir);
          dir.createSync(recursive: true);
          await tomSecretsOwnerOnly(dir.path, directory: true);
        }
        final target = to == TomSecretsStorageKind.github
            ? TomSecretsGitHubRealmStorage(
                _github(body['token']! as String),
                repository!,
              )
            : TomSecretsDirectoryRealmStorage(
                Directory(_realmDirectory(client.id, realm.id)),
              );
        for (final vault in vaults) {
          final head = (await from.index(vault))?.head;
          if (head == null) continue;
          final bytes = await from.blob(vault, '${head['blob']}');
          if (bytes == null) continue;
          final previous = await target.index(vault);
          final record = <String, Object?>{
            ...head,
            // The new storage holds this version as its first: the write
            // record keeps its signed fields, the previous blob is the
            // new storage's own (empty for a new vault).
            'previousBlob': previous?.head?['blob'] ?? '',
            'migrated': realm.storage.name,
          };
          await target.write(
            TomSecretsVaultIndex(vault, [record]),
            bytes,
            to == TomSecretsStorageKind.github ? 1 << 30 : _keep(client),
          );
        }
      } on Object {
        await tenancy.change(() => realm.mode = before);
        rethrow;
      }
      if (realm.storage == TomSecretsStorageKind.local &&
          to == TomSecretsStorageKind.github) {
        final old = Directory(_realmDirectory(client.id, realm.id));
        if (old.existsSync()) _setAside(client.id, realm.id, old);
      }
      if (realm.storage == TomSecretsStorageKind.github) {
        // The repository stays as it is; the server forgets its token.
        await secrets.delete(realm.tokenHandle);
      }
      await tenancy.change(
        () => tenancy.realms['${client.id}/${realm.id}'] = moved,
      );
      return {...await _realmList(client), ...answer};
    });
  }

  /// Moves [dir] (a realm's directory) under `removed/`, kept until the
  /// owner purges it.
  void _setAside(String client, String realm, Directory dir) {
    final to = Directory(
      p.join(
        directory,
        'removed',
        client,
        '$realm-${_now.millisecondsSinceEpoch}',
      ),
    );
    to.parent.createSync(recursive: true);
    dir.renameSync(to.path);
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
    if (realm.storage == TomSecretsStorageKind.object) {
      final storage = _storage(realm) as TomSecretsObjectRealmStorage;
      if (body['purge'] == true) {
        await storage.removeAll();
      } else {
        await storage.moveTo(
          'removed/${client.id}/${realm.id}-${_now.millisecondsSinceEpoch}/',
        );
      }
    }
    if (realm.storage == TomSecretsStorageKind.github) {
      await secrets.delete(realm.tokenHandle);
    }
    await tenancy.change(
      () => tenancy.realms.remove('${client.id}/${realm.id}'),
    );
    return _realmList(client);
  }

  // --- owner requests --------------------------------------------------------

  /// `POST /v1/owner`: an `owner.request` signed by owner keys, or an
  /// `owner.cosign` adding one owner key's signature to a proposal (K3,
  /// protocol.md 6.26). [loopback]: it came from the loopback address.
  ///
  /// A request that reads needs one owner signature; one that changes
  /// anything needs signatures of `threshold` different owner keys. With
  /// fewer it is kept as a proposal for 7 days and answered
  /// `owner.proposal`; the cosignature that reaches the threshold applies
  /// it and answers what the request answers.
  Future<Map<String, Object?>> owner(
    Map<String, Object?> envelope, {
    required bool loopback,
  }) async =>
      ownerProven(await authenticateOwner(envelope, loopback: loopback));

  /// Verifies the owner's [envelope] (protocol.md 6.18, 6.26): from the
  /// loopback address where `owner.loopbackOnly` asks it; an
  /// `owner.request` signed by at least one owner key, its time and nonce
  /// (taken here); an `owner.cosign` with a new owner key's signature over
  /// a waiting proposal. Throws [TomSecretsStoreError] as the protocol
  /// answers a refusal. [ownerProven] then applies or proposes it.
  Future<TomSecretsOwnerProof> authenticateOwner(
    Map<String, Object?> envelope, {
    required bool loopback,
  }) async {
    if (config.ownerLoopbackOnly && !loopback) {
      throw _denied('owner', 'owner requests only on the loopback address');
    }
    await tenancy.refresh();
    if (envelope['op'] == 'owner.cosign') return _cosignProof(envelope);
    if (envelope['op'] != 'owner.request') {
      throw _malformed('op', 'an owner.request or owner.cosign is expected');
    }
    final body = envelope['body'];
    final nonce = envelope['nonce'];
    final time = envelope['time'];
    if (body is! String ||
        (envelope['signature'] is! String && envelope['signatures'] is! List)) {
      throw _malformed('owner', 'body and signature(s) are expected');
    }
    final message = ownerRequestBytes(server, body, '$nonce', '$time');
    final signed = await _ownerSignatures(message, envelope);
    if (signed.isEmpty) {
      throw _denied('bad_signature', 'the owner signature does not verify');
    }
    final Map<String, Object?> request;
    try {
      request = (jsonDecode(body) as Map).cast<String, Object?>();
    } on Object {
      throw _malformed('body', 'the body is no JSON object');
    }
    // The time and nonce are checked once, at the proposal: a cosignature
    // covers the same bytes and needs no envelope of its own.
    await _checkRequestTime(nonce, time);
    return TomSecretsOwnerProof._(
      signed,
      request: request,
      body: body,
      nonce: '$nonce',
      time: '$time',
    );
  }

  /// Applies or proposes what [proof] ([authenticateOwner]) verified.
  Future<Map<String, Object?>> ownerProven(TomSecretsOwnerProof proof) async {
    final proposalId = proof.proposal;
    if (proposalId != null) return _cosign(proposalId, proof.signers);
    final request = proof.request!;
    final signed = proof.signers;
    final body = proof.body!;
    final nonce = proof.nonce;
    final time = proof.time;
    final op = '${request['op']}';
    if (tomSecretsOwnerReadRequests.contains(op) ||
        signed.length >= keys.ownerSet.threshold) {
      return _ownerApplyAudited(request, signed.keys);
    }
    if (!_ownerRequests.contains(op)) {
      throw TomSecretsStoreError(
        400,
        'unsupported',
        'no owner request $op',
        details: {'op': op},
      );
    }
    // At most tomSecretsMaxOwnerProposals wait at once, counted under the
    // proposals' lock so two instances do not both take the last place.
    final proposal = await tenancy.database.lockedOwnerProposals(() async {
      if ((await proposals.open(_now)).length >= tomSecretsMaxOwnerProposals) {
        throw const TomSecretsStoreError(
          429,
          'rate_limited',
          '$tomSecretsMaxOwnerProposals owner proposals wait already: sign '
              'one, or let one expire',
          reason: 'proposals',
        );
      }
      return proposals.add(
        body: body,
        nonce: nonce,
        time: time,
        signatures: signed,
        now: _now,
      );
    });
    tomLog.info(
      'store: owner request $op proposed (${proposal.id}), '
      '${signed.length} of ${keys.ownerSet.threshold} signatures',
    );
    return _proposalInfo(proposal, op: 'owner.proposal');
  }

  /// The owner requests that change something.
  static const Set<String> _ownerRequests = {
    'owner.client.create',
    'owner.client.update',
    'owner.client.suspend',
    'owner.client.remove',
    'owner.realm.map',
    'owner.invite.create',
    'owner.invite.revoke',
    'owner.admission.import',
    'owner.keys.set',
  };

  /// The bytes an owner signature covers: `lps(server) || lps(body) ||
  /// lps(nonce) || lps(time)` (protocol.md 6.18).
  static Uint8List ownerRequestBytes(
    String server,
    String body,
    String nonce,
    String time,
  ) =>
      (BytesBuilder()
            ..add(tomLps(server))
            ..add(tomLps(body))
            ..add(tomLps(nonce))
            ..add(tomLps(time)))
          .toBytes();

  /// The owner keys whose signatures in [envelope] verify over [message]:
  /// fingerprint to signature. `signature` alone is tried under every key;
  /// a key counts once.
  Future<Map<String, String>> _ownerSignatures(
    Uint8List message,
    Map<String, Object?> envelope,
  ) async {
    final candidates = <({String? key, String signature})>[
      if (envelope['signature'] case final String sig)
        (key: null, signature: sig),
      if (envelope['signatures'] case final List list)
        for (final e in list)
          if (e is Map && e['signature'] is String)
            (key: e['key'] as String?, signature: e['signature']! as String),
    ];
    final verified = <String, String>{};
    for (final c in candidates) {
      final Uint8List sig;
      try {
        sig = base64.decode(c.signature);
      } on FormatException {
        continue;
      }
      for (final k in keys.ownerSet.keys) {
        if (verified.containsKey(k.fingerprint)) continue;
        if (c.key != null && c.key != k.fingerprint) continue;
        if (await tomSecretsCompositeVerify(
          message,
          sig,
          k.publicKey,
          'tsm-owner-request-v1',
        )) {
          verified[k.fingerprint] = c.signature;
          break;
        }
      }
    }
    return verified;
  }

  /// `owner.cosign {id, signature: {key, signature}}`: one more owner key's
  /// signature over the proposal's bytes; the one that reaches the
  /// threshold applies the request.
  Future<TomSecretsOwnerProof> _cosignProof(
    Map<String, Object?> envelope,
  ) async {
    final id = envelope['id'];
    final signature = envelope['signature'];
    if (id is! String ||
        signature is! Map ||
        signature['key'] is! String ||
        signature['signature'] is! String) {
      throw _malformed(
        'owner',
        'id and signature {key, signature} are expected',
      );
    }
    final proposal = await proposals.find(id, _now);
    if (proposal == null) {
      throw const TomSecretsStoreError(
        404,
        'not_found',
        'no such proposal, or it expired',
        reason: 'proposal',
      );
    }
    final added = await _ownerSignatures(
      ownerRequestBytes(server, proposal.body, proposal.nonce, proposal.time),
      {
        'signatures': [signature],
      },
    );
    final fresh = {
      for (final e in added.entries)
        if (!proposal.signatures.containsKey(e.key)) e.key: e.value,
    };
    if (added.isEmpty) {
      throw _denied('bad_signature', 'the signature does not verify');
    }
    if (fresh.isEmpty) {
      throw _denied('signed', 'this owner key signed the proposal already');
    }
    return TomSecretsOwnerProof._(fresh, proposal: proposal.id);
  }

  /// Adds the verified [fresh] signatures to the proposal [id]; the one
  /// that reaches the threshold applies it. The proposal is read, extended
  /// and written (or deleted when complete) under the proposals' lock across
  /// every instance, so no signature is lost to a cosignature at another
  /// instance; only the instance that deleted it applies the request, after
  /// the lock, so it is applied once.
  Future<Map<String, Object?>> _cosign(
    String id,
    Map<String, String> fresh,
  ) async {
    final (:proposal, :complete) = await tenancy.database.lockedOwnerProposals(
      () async {
        final found = await proposals.find(id, _now);
        if (found == null) {
          throw const TomSecretsStoreError(
            404,
            'not_found',
            'no such proposal, or it expired',
            reason: 'proposal',
          );
        }
        final signed = TomSecretsOwnerProposal(
          id: found.id,
          body: found.body,
          nonce: found.nonce,
          time: found.time,
          signatures: {...found.signatures, ...fresh},
          proposedBy: found.proposedBy,
          created: found.created,
          expires: found.expires,
        );
        if (signed.signatures.length >= keys.ownerSet.threshold) {
          if (!await proposals.remove(signed.id)) {
            throw const TomSecretsStoreError(
              404,
              'not_found',
              'no such proposal, or it expired',
              reason: 'proposal',
            );
          }
          return (proposal: signed, complete: true);
        }
        await proposals.update(signed);
        return (proposal: signed, complete: false);
      },
    );
    if (!complete) return _proposalInfo(proposal, op: 'owner.proposal');
    final request = proposal.request;
    tomLog.info(
      'store: owner request ${request['op']} (${proposal.id}) applied with '
      '${proposal.signatures.length} signatures',
    );
    return _ownerApplyAudited(request, proposal.signatures.keys);
  }

  Map<String, Object?> _proposalInfo(
    TomSecretsOwnerProposal proposal, {
    String? op,
  }) => {
    'op': ?op,
    'id': proposal.id,
    'body': proposal.body,
    'request': proposal.request,
    'nonce': proposal.nonce,
    'time': proposal.time,
    'signers': proposal.signatures.keys.toList(),
    'signerLabels': [
      for (final fp in proposal.signatures.keys)
        keys.ownerSet.byFingerprint(fp)?.label,
    ],
    'needed': keys.ownerSet.threshold - proposal.signatures.length,
    'threshold': keys.ownerSet.threshold,
    'proposedBy': proposal.proposedBy,
    'created': proposal.created.toUtc().toIso8601String(),
    'expires': proposal.expires.toUtc().toIso8601String(),
  };

  /// Applies [request], signed by the owner keys [signers], and records a
  /// change (not a read) in the audit trail, refused or not.
  Future<Map<String, Object?>> _ownerApplyAudited(
    Map<String, Object?> request,
    Iterable<String> signers,
  ) async {
    final op = '${request['op']}';
    if (tomSecretsOwnerReadRequests.contains(op) || op == 'owner.audit') {
      return _ownerApply(request);
    }
    final client = request['client'] is String
        ? request['client']! as String
        : null;
    Future<void> record(TomAuditOutcome outcome, [String? detail]) =>
        audit.record(
          target: TomSecretsAuditTargets.owner,
          key: op,
          event: op,
          action: TomAuditAction.execute,
          actor: signers.join(','),
          tenant: client,
          outcome: outcome,
          details: {
            for (final e in request.entries)
              if (const {
                'client',
                'realm',
                'invitation',
                'suspended',
                'purge',
                'threshold',
              }.contains(e.key))
                e.key: e.value,
            'signers': signers.toList(),
          },
          detail: detail,
        );
    try {
      final answer = await _ownerApply(request);
      await record(TomAuditOutcome.succeeded);
      return answer;
    } on TomSecretsStoreError catch (e) {
      await record(TomAuditOutcome.failed, '${e.kind}: ${e.message}');
      rethrow;
    }
  }

  /// `owner.audit {target?, key?, client?, since?, limit?}`: the audit
  /// trail's records, newest first, across every instance (protocol.md
  /// 6.18).
  Future<Map<String, Object?>> _ownerAudit(Map<String, Object?> r) async {
    final since = r['since'] is String
        ? DateTime.tryParse('${r['since']}')
        : null;
    if (r['since'] != null && since == null) {
      throw _malformed('since', 'an RFC 3339 time');
    }
    final limit = r['limit'] is int ? r['limit']! as int : 100;
    if (limit < 1 || limit > 1000) throw _malformed('limit', '1 to 1000');
    return {
      'op': 'owner.auditList',
      'records': await audit.query(
        target: r['target'] as String?,
        key: r['key'] as String?,
        tenant: r['client'] as String?,
        from: since,
        limit: limit,
      ),
    };
  }

  Future<Map<String, Object?>> _ownerApply(Map<String, Object?> request) =>
      switch (request['op']) {
        'owner.client.create' => _ownerCreate(request),
        'owner.client.update' => _ownerUpdate(request),
        'owner.client.suspend' => _ownerSuspend(request),
        'owner.client.remove' => _ownerRemove(request),
        'owner.clients' => _ownerClients(),
        'owner.realms' => _ownerRealms(request),
        'owner.realm.map' => _ownerMap(request),
        'owner.invite.create' => _inviteCreate(request),
        'owner.invites' => _invites(request),
        'owner.invite.revoke' => _inviteRevoke(request),
        'owner.admission.import' => _admissionImport(request),
        'owner.proposals' => _ownerProposals(),
        'owner.audit' => _ownerAudit(request),
        'owner.keys.set' => _ownerKeysSet(request),
        'owner.backup.run' => backupRun(request),
        'owner.backups' => _ownerBackups(),
        _ => throw TomSecretsStoreError(
          400,
          'unsupported',
          'no owner request ${request['op']}',
          details: {'op': '${request['op']}'},
        ),
      };

  // --- [D] backups (protocol.md 6.25) --------------------------------------

  /// `owner.backup.run {targets?, sealed?, recipients?}`: an export of the
  /// store written now, its snapshot taken with this instance's writes held
  /// back ([withWritesPaused]); sealed to the owner's backup recipients
  /// (B3: the request's `recipients`, else `store.backupRecipients`) when
  /// [r]'s `sealed`; into [backupDirectory] (its newest `store.backupKeep`
  /// kept, `last.json` naming the newest) and sent to every target
  /// (`path:`, `object:`, `git:`, [TomSecretsBackupTarget]). Every target
  /// is checked before the snapshot. Answers `owner.backupInfo`.
  Future<Map<String, Object?>> backupRun(Map<String, Object?> r) async {
    TomSecretsStoreError refuse(String reason, String message) =>
        TomSecretsStoreError(400, 'malformed', message, reason: reason);
    final List<TomSecretsBackupTarget> targets;
    try {
      targets = [
        for (final t in (r['targets'] as List?) ?? const [])
          TomSecretsBackupTarget.parse('$t'),
      ];
    } on TomSecretsBackupException catch (e) {
      throw refuse('target', e.message);
    }
    if (targets.whereType<TomSecretsObjectTarget>().isNotEmpty &&
        config.backupObject == null) {
      throw refuse(
        'target',
        'an object: target needs store.backupObject in the server\'s '
            'configuration',
      );
    }
    final sealed = r['sealed'] == true;
    List<TomSecretsAgeRecipient> recipients = const [];
    if (sealed) {
      final given = r['recipients'];
      final texts = given is List
          ? [for (final g in given) '$g']
          : config.backupRecipients;
      try {
        recipients = tomSecretsBackupRecipients(texts.join('\n'));
      } on TomSecretsBackupException catch (e) {
        throw refuse(
          'recipients',
          '${e.message} (a sealed backup names its recipients, or set '
              'store.backupRecipients)',
        );
      }
    }
    final created = _now;
    final id = [for (var i = 0; i < 16; i++) _random.nextInt(256)];
    final header = sealed ? tomSecretsBackupHeaderLine(created, id) : null;
    final members = await withWritesPaused(
      () => tomSecretsBackupMembers(
        this,
        created,
        headerHash: header == null ? null : sha256.convert(header).toString(),
      ),
    );
    final tar = tomSecretsBackupTar(members);
    final bytes = header == null
        ? tar
        : await tomSecretsSealBackup(header, tar, recipients);
    final name = tomSecretsBackupFileName(created, sealed: sealed);
    final folder = Directory(backupDirectory);
    if (!folder.existsSync()) {
      folder.createSync(recursive: true);
      // Group-readable: the host's backup account reads the exports
      // through the folder's group, never the store's own folder. A folder
      // the operator made (a volume's root) keeps the mode it was given.
      await tomSecretsChmod(folder.path, 488); // 0750
    }
    final temp = File(p.join(folder.path, '.$name.part'))
      ..writeAsBytesSync(bytes, flush: true);
    await tomSecretsChmod(temp.path, 416); // 0640
    temp.renameSync(p.join(folder.path, name));
    final info = TomSecretsBackupInfo(
      file: name,
      size: bytes.length,
      created: created,
      sealed: sealed,
      targets: [for (final t in targets) t.spec],
    );
    final context = TomSecretsBackupTargetContext(
      object: config.backupObject,
      secrets: secrets,
      client: backupHttpClient,
    );
    final failed = <String>[];
    for (final t in targets) {
      try {
        await tomSecretsSendBackup(t, (
          name: name,
          bytes: bytes,
          // A sealed export is never unpacked anywhere but where it opens.
          members: sealed ? const [] : members,
          info: info,
        ), context);
      } on Object catch (e) {
        failed.add('${t.spec}: $e');
      }
    }
    final last = File(p.join(folder.path, '.last.json.part'))
      ..writeAsStringSync(jsonEncode(info.toJson()), flush: true);
    await tomSecretsChmod(last.path, 416);
    last.renameSync(p.join(folder.path, 'last.json'));
    final kept = _backupFiles();
    for (final old in kept.skip(config.backupKeep)) {
      File(p.join(folder.path, old.file)).deleteSync();
    }
    await audit.record(
      target: TomSecretsAuditTargets.owner,
      key: 'owner.backup.run',
      event: 'owner.backup.run',
      action: TomAuditAction.execute,
      actor: 'owner',
      outcome: failed.isEmpty
          ? TomAuditOutcome.succeeded
          : TomAuditOutcome.failed,
      details: {
        'file': name,
        'size': bytes.length,
        'sealed': sealed,
        'targets': [for (final t in targets) t.spec],
        if (failed.isNotEmpty) 'failed': failed,
      },
    );
    if (failed.isNotEmpty) {
      throw TomSecretsStoreError(
        503,
        'unavailable',
        'the export $name is in the backup folder, but a target failed: '
            '${failed.join('; ')}',
        reason: 'target',
      );
    }
    return {'op': 'owner.backupInfo', ...info.toJson()};
  }

  /// **[D]** The HTTP client of the backup targets (a test's object store
  /// or git server), or null for the default.
  http.Client? backupHttpClient;

  /// The exports in [backupDirectory], newest first.
  List<TomSecretsBackupInfo> _backupFiles() {
    final dir = Directory(backupDirectory);
    if (!dir.existsSync()) return const [];
    return [
      for (final f in dir.listSync().whereType<File>())
        if (tomSecretsBackupCreatedOf(p.basename(f.path)) case final at?)
          TomSecretsBackupInfo(
            file: p.basename(f.path),
            size: f.lengthSync(),
            created: at,
            sealed: tomSecretsBackupIsSealedName(f.path),
          ),
    ]..sort((a, b) => b.created.compareTo(a.created));
  }

  /// **[D]** The newest backup written ([backupDirectory]'s `last.json`),
  /// or null before the first.
  TomSecretsBackupInfo? get lastBackup => tomSecretsLastBackup(backupDirectory);

  /// `owner.backups {}`: the exports the backup folder keeps.
  Future<Map<String, Object?>> _ownerBackups() async => {
    'op': 'owner.backupList',
    'backups': [for (final b in _backupFiles()) b.toJson()],
  };

  /// **[D]** Puts [export] back into this store, which holds no client yet
  /// (a server restored from a backup, protocol.md 6.25): the clients,
  /// realms and device lists, each realm's kept vault versions (but a
  /// `github` realm's, which stay in its repository), head log and realm
  /// audit. [tokens] are the `github` realms' tokens by `<client>/<realm>`,
  /// which the export never holds. Refused, nothing written: an export of
  /// another identity key (put the server's `keys/` back first) and a store
  /// that holds clients. Answers the realms restored and the `github`
  /// realms still without a token.
  Future<({int clients, int realms, int vaults, List<String> needToken})>
  restoreFrom(
    TomSecretsBackupExport export, {
    Map<String, String> tokens = const {},
  }) async {
    if (export.server != server) {
      throw TomSecretsBackupException(
        'the export was made under the identity key ${export.server}, this '
        'server holds $server: put the old server\'s keys/ back first',
      );
    }
    await tenancy.refresh();
    if (tenancy.clients.isNotEmpty) {
      throw const TomSecretsBackupException(
        'this store holds clients already: restore into an empty store',
      );
    }
    final clients = export.clients;
    final realms = [for (final c in clients) ...export.realmsOf(c.id)];
    var vaults = 0;
    for (final realm in realms) {
      if (realm.storage == TomSecretsStorageKind.github) continue;
      final storage = _storage(realm);
      for (final v in export.vaultsOf(realm.client, realm.id)) {
        await storage.restore(v.index, v.blobs);
        vaults++;
      }
      for (final (name, file) in [
        (
          'leaves.json',
          p.join(directory, 'logs', realm.client, '${realm.id}.json'),
        ),
        (
          'audit.jsonl',
          p.join(directory, 'realm-audit', realm.client, '${realm.id}.jsonl'),
        ),
        (
          'audit.state.json',
          p.join(
            directory,
            'realm-audit',
            realm.client,
            '${realm.id}.state.json',
          ),
        ),
      ]) {
        // Written as an older server kept them: the head log and the audit
        // take them into the database at their first use.
        final bytes = export.logOf(realm.client, realm.id, name);
        if (bytes == null) continue;
        File(file)
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(bytes, flush: true);
      }
    }
    final needToken = <String>[];
    for (final realm in realms) {
      if (realm.storage != TomSecretsStorageKind.github) continue;
      final token = tokens['${realm.client}/${realm.id}'];
      if (token == null) {
        needToken.add('${realm.client}/${realm.id}');
      } else {
        await secrets.write(realm.tokenHandle, token);
      }
    }
    await tenancy.change(() {
      for (final c in clients) {
        tenancy.clients[c.id] = c;
      }
      for (final r in realms) {
        tenancy.realms['${r.client}/${r.id}'] = r;
      }
    });
    return (
      clients: clients.length,
      realms: realms.length,
      vaults: vaults,
      needToken: needToken,
    );
  }

  /// `owner.proposals {}`: the waiting owner requests, each with what it
  /// does and who signed it.
  Future<Map<String, Object?>> _ownerProposals() async => {
    'op': 'owner.proposalList',
    'owners': {
      'keys': [for (final k in keys.ownerSet.keys) k.toJson()],
      'threshold': keys.ownerSet.threshold,
    },
    'proposals': [
      for (final proposal in await proposals.open(_now))
        _proposalInfo(proposal),
    ],
  };

  /// `owner.keys.set {keys, threshold}`: a new owner set (it met the old
  /// threshold to get here); the waiting proposals are dropped.
  Future<Map<String, Object?>> _ownerKeysSet(Map<String, Object?> r) async {
    final TomSecretsOwnerSet set;
    try {
      set = TomSecretsOwnerSet.fromJson({
        'keys': r['keys'],
        'threshold': r['threshold'],
      });
    } on TomSecretsRelayConfigException catch (e) {
      throw _malformed('keys', e.message);
    }
    await keys.setOwnerSet(set);
    final dropped = await proposals.clear();
    tomLog.info(
      'store: owner set changed: ${set.keys.length} keys, threshold '
      '${set.threshold}; $dropped waiting proposals dropped',
    );
    return {
      'op': 'ok',
      'keys': [for (final k in set.keys) k.toJson()],
      'threshold': set.threshold,
      'droppedProposals': dropped,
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
    return {
      'op': 'owner.request',
      'body': body,
      'nonce': nonce,
      'time': time,
      'signature': base64.encode(
        await owner.sign(
          ownerRequestBytes(server, body, nonce, time),
          'tsm-owner-request-v1',
        ),
      ),
    };
  }

  /// **[D]** The cosignature of [proposal] (an entry of
  /// `owner.proposalList`) by [owner]: the `owner.cosign` to post (K3).
  static Future<Map<String, Object?>> cosignOwnerProposal(
    TomSecretsCompositeKey owner,
    String server,
    Map<String, Object?> proposal,
  ) async => {
    'op': 'owner.cosign',
    'id': proposal['id'],
    'signature': {
      'key': owner.fingerprint,
      'signature': base64.encode(
        await owner.sign(
          ownerRequestBytes(
            server,
            proposal['body']! as String,
            proposal['nonce']! as String,
            proposal['time']! as String,
          ),
          'tsm-owner-request-v1',
        ),
      ),
    },
  };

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
      'devices': _clientDevices(c),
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
    for (final i in tenancy.invitations.values) {
      if (i.client == c.id && i.state == TomSecretsInvitationState.open) {
        await _endInvitation(
          i,
          TomSecretsInvitationState.burnt,
          'client_removed',
        );
      }
    }
    await tenancy.change(() {
      tenancy.clients.remove(c.id);
      // The tenant's rows go with a purge; else its record stays removed.
      if (r['purge'] == true) tenancy.purgeOnRemove.add(c.id);
    });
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
            'mode': realm.mode.name,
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

  // --- invitations (protocol.md 6.19) ----------------------------------------

  /// Records an invitation's [entry] (`event`, `invitation`, `client`, ...)
  /// in the audit trail: who was admitted, which invitation burnt or was
  /// revoked; never a secret.
  Future<void> _audit(Map<String, Object?> entry) => audit.record(
    target: TomSecretsAuditTargets.invitation,
    key: '${entry['invitation']}',
    event: '${entry['event']}',
    tenant: entry['client'] as String?,
    outcome: entry['event'] == 'invitation_wrong_code'
        ? TomAuditOutcome.denied
        : TomAuditOutcome.succeeded,
    details: {
      for (final e in entry.entries)
        if (e.key != 'event' && e.key != 'invitation' && e.key != 'client')
          e.key: e.value,
    },
  );

  /// Ends [i] in [state] for [reason]: its `w` forgotten.
  Future<void> _endInvitation(
    TomSecretsInvitationRecord i,
    TomSecretsInvitationState state,
    String reason,
  ) async {
    await secrets.delete(i.wHandle);
    await secrets.delete(i.proofKeyHandle);
    await tenancy.change(() {
      i
        ..state = state
        ..ended = _now
        ..endReason = reason;
    });
    await _audit({
      'event': 'invitation_${state.name}',
      'invitation': i.id,
      'client': i.client,
      'reason': reason,
    });
  }

  Map<String, Object?> _invitationInfo(TomSecretsInvitationRecord i) => {
    'invitation': i.id,
    'client': i.client,
    'created': i.created.toIso8601String(),
    'expires': i.expires.toIso8601String(),
    'state': i.state.name,
    'failures': i.failures,
    'code': i.code,
    'firstRealm': ?i.firstRealm,
    'note': ?i.note,
    'redeemed': ?i.redeemed,
    'ended': ?i.ended?.toIso8601String(),
    'endReason': ?i.endReason,
  };

  Future<Map<String, Object?>> _inviteCreate(Map<String, Object?> r) async {
    final client = _ownedClient(r['client']);
    final via = r['via'] ?? 'direct';
    final String linkAddress;
    String? relay;
    if (via == 'tunnel') {
      relay = (r['relay'] as String?) ?? config.tunnelRelay;
      if (relay == null || !RegExp(r'^tsm:https://[^/]+$').hasMatch(relay)) {
        throw const TomSecretsStoreError(
          400,
          'unsupported',
          'an invitation through a tunnel names its relay, tsm:https://<relay> '
              '(relay, else tunnel.relay)',
          reason: 'relay',
        );
      }
      linkAddress = relay.substring('tsm:'.length);
    } else if (via == 'direct' || via == 'e2e') {
      // R1 and R4 (protocol.md 6.22): the link names the server's public
      // address; behind a third-party tunnel that is the tunnel's host,
      // and the device runs everything end to end through /v1/e2e there.
      final address = publicUrl;
      if (address == null || !address.startsWith('https://')) {
        throw const TomSecretsStoreError(
          400,
          'unsupported',
          'set relay.publicUrl to the https address devices reach this '
              'server at: an invitation link names it (or invite through the '
              'tunnel)',
          reason: 'publicUrl',
        );
      }
      linkAddress = address;
    } else {
      throw _malformed('via', 'direct, tunnel or e2e');
    }
    final days = (r['expiresDays'] as num?)?.toInt() ?? 7;
    if (days < 1 || days > tomSecretsInvitationMaxDays) {
      throw _malformed(
        'expiresDays',
        'an invitation is valid 1 to $tomSecretsInvitationMaxDays days',
      );
    }
    final codeKind = r['code'] ?? 'digits';
    if (codeKind != 'digits' && codeKind != 'words') {
      throw _malformed('code', 'digits or words');
    }
    final firstRealm = r['firstRealm'] as String?;
    if (firstRealm != null &&
        !const {'local', 'github', 'object'}.contains(firstRealm)) {
      throw _malformed('firstRealm', 'local, github or object');
    }
    if (firstRealm != null &&
        !client.policy.storageKinds.any((k) => k.name == firstRealm)) {
      throw _denied('policy', 'the policy does not allow $firstRealm storage');
    }
    // One invitation for a client's first device; another only when the
    // owner asks for it (a lost first device before a second joined).
    final earlier = [
      for (final i in tenancy.invitations.values)
        if (i.client == client.id &&
            (i.state == TomSecretsInvitationState.open ||
                i.state == TomSecretsInvitationState.used))
          i,
    ];
    if ((earlier.isNotEmpty || client.admins != null) && r['again'] != true) {
      throw _denied(
        'exists',
        'the client has an admitted device or an open invitation: invite '
            'again only on purpose (again)',
      );
    }
    final id = tomSecretsInvitationNewId(random: _random);
    final secret = tomSecretsInvitationNewSecret(random: _random);
    final code = tomSecretsInvitationNewCode(
      words: codeKind == 'words' ? tomSecretsIdentityWordList : null,
      random: _random,
    );
    final normal = tomSecretsInvitationCode(
      code,
      tomSecretsIdentityWordList.toSet(),
    )!;
    final secretBytes = base64Url.decode('$secret==');
    final w = tomSecretsInvitationW(secretBytes, normal);
    final record = TomSecretsInvitationRecord(
      id: id,
      client: client.id,
      created: _now,
      expires: _now.add(Duration(days: days)),
      code: codeKind as String,
      firstRealm: firstRealm,
      note: r['note'] as String?,
      via: via as String,
      relay: relay,
    );
    await secrets.write(record.wHandle, w.toRadixString(16));
    // The proof key of an offline admission (protocol.md 6.23), kept as `w`
    // is: neither reveals the link secret or the code.
    await secrets.write(
      record.proofKeyHandle,
      base64.encode(tomSecretsAdmissionKey(secretBytes, normal)),
    );
    await tenancy.change(() => tenancy.invitations[id] = record);
    await _audit({
      'event': 'invitation_created',
      'invitation': id,
      'client': client.id,
    });
    final link = TomSecretsInvitationLink(
      via: switch (via) {
        'tunnel' => TomSecretsInvitationVia.tunnel,
        'e2e' => TomSecretsInvitationVia.e2e,
        _ => TomSecretsInvitationVia.direct,
      },
      address: 'https://${Uri.parse(linkAddress).authority.toLowerCase()}',
      invitation: id,
      fingerprint: server,
      secret: secret,
    );
    return {
      'op': 'owner.invitation',
      'invitation': id,
      'link': link.text,
      'code': code,
      'expires': record.expires.toIso8601String(),
      'fingerprint': server,
      'words': keys.identity.words,
      'identity': base64.encode(keys.identity.publicKey),
      'serverKey': (await linkKey()).statement,
      'via': via,
      'relay': ?relay,
    };
  }

  Future<Map<String, Object?>> _invites(Map<String, Object?> r) async => {
    'op': 'owner.invitationList',
    'invitations': [
      for (final i in tenancy.invitations.values)
        if (r['client'] == null || r['client'] == i.client) _invitationInfo(i),
    ],
  };

  Future<Map<String, Object?>> _inviteRevoke(Map<String, Object?> r) async {
    final i = tenancy.invitations[r['invitation']];
    if (i == null) {
      throw const TomSecretsStoreError(
        404,
        'not_found',
        'no such invitation',
        reason: 'invitation',
      );
    }
    if (i.state != TomSecretsInvitationState.open) {
      throw _denied('closed', 'the invitation is ${i.state.name}');
    }
    await _endInvitation(i, TomSecretsInvitationState.revoked, 'revoked');
    return {'op': 'ok'};
  }

  /// Counts a wrong code (or a wrong proof) for [i] from [address];
  /// answers the tries left, burning it at the last.
  Future<int> _wrongCode(TomSecretsInvitationRecord i, String address) async {
    await tenancy.change(() => i.failures++);
    await _audit({
      'event': 'invitation_wrong_code',
      'invitation': i.id,
      'client': i.client,
      'address': address,
      'failures': i.failures,
    });
    final left = tomSecretsInvitationTries - i.failures;
    if (left <= 0) {
      await _endInvitation(i, TomSecretsInvitationState.burnt, 'wrong_code');
      return 0;
    }
    return left;
  }

  /// **[D]** `owner.admission.import {file}` (protocol.md 6.23): an
  /// admission request file opened with the server link key, its invitation
  /// checked open and this server's, its proof (a wrong one counts as a
  /// wrong code), its signatures and time; the device admitted as a
  /// redemption admits it, the invitation used; answered with the answer
  /// file, signed by the identity key and sealed to the device's slot key.
  Future<Map<String, Object?>> _admissionImport(Map<String, Object?> r) async {
    final text = r['file'];
    if (text is! String || text.isEmpty) {
      throw _malformed('file', 'the admission request file is expected');
    }
    final link = await linkKey();
    final seed = link.key.seed;
    final member = await TomSecretsMemberKey.fromSeed(seed);
    seed.fillRange(0, seed.length, 0);
    final Map<String, Object?> request;
    try {
      final plain = await tomSecretsAgeDecrypt(
        Uint8List.fromList(utf8.encode(text)),
        [TomSecretsAgeHybridIdentity(member)],
      );
      request = (jsonDecode(utf8.decode(plain)) as Map).cast<String, Object?>();
    } on Object {
      throw _malformed(
        'file',
        'the file is no admission request sealed to this server',
      );
    } finally {
      member.dispose();
    }
    if (request['format'] != 'tsm-admission-request' ||
        request['version'] != 1 ||
        request['server'] != server) {
      throw _malformed(
        'file',
        'the file is no admission request for this server',
      );
    }
    final i = tenancy.invitations[request['invitation']];
    if (i == null) {
      throw const TomSecretsStoreError(
        404,
        'not_found',
        'no such invitation',
        reason: 'invitation',
      );
    }
    if (i.state == TomSecretsInvitationState.open && !i.expires.isAfter(_now)) {
      await _endInvitation(i, TomSecretsInvitationState.expired, 'expired');
    }
    if (i.state != TomSecretsInvitationState.open) {
      throw _denied(i.state.name, 'the invitation is ${i.state.name}');
    }
    final key = await secrets.read(i.proofKeyHandle);
    if (key == null ||
        !tomSecretsAdmissionMacValid(
          base64.decode(key),
          tomSecretsAdmissionRequestLabel,
          request,
        )) {
      final left = await _wrongCode(i, 'file');
      throw TomSecretsStoreError(
        403,
        'denied',
        left == 0
            ? 'the proof is wrong (the link or the code); the invitation is '
                  'burnt now'
            : 'the proof is wrong (the link or the code); $left tries are left',
        reason: 'wrong_code',
        details: {'left': left},
      );
    }
    if (!await tomSecretsAdmissionRequestSigned(request)) {
      throw _denied('bad_signature', 'the request is not signed by its key');
    }
    final created = DateTime.tryParse('${request['created']}');
    if (created == null ||
        created.isBefore(i.created.subtract(config.requestClockSkew)) ||
        created.isAfter(_now.add(config.requestClockSkew))) {
      throw _denied(
        'time',
        'the request was not made while the invitation ran',
      );
    }
    final decision = await _enrol(i, {
      'device': request['device'],
      'platform': request['platform'],
      'approverKey': request['approverKey'],
      'slotKey': request['slotKey'],
      if (request['create'] != null) 'create': request['create'],
    }, 'file');
    final enrolled = decision.enrolled;
    if (enrolled == null) {
      throw _denied(decision.reason!, decision.message ?? decision.reason!);
    }
    final realm = enrolled['realm']! as String;
    final tunnel = i.via == 'tunnel';
    final relayHost = tunnel
        ? Uri.parse(i.relay!.substring('tsm:'.length)).authority
        : null;
    final publicHost = publicUrl == null
        ? null
        : Uri.parse(publicUrl!).authority;
    final e2e = i.via == 'e2e';
    final locator = tunnel
        ? 'tsm:tunnel+https://$relayHost/$server/${i.client}/$realm/primary.kdbx'
        : 'tsm:${e2e ? 'e2e+' : ''}https://$publicHost/${i.client}/$realm/'
              'primary.kdbx';
    final answer = <String, Object?>{
      'format': 'tsm-admission-answer',
      'version': 1,
      'invitation': i.id,
      'server': server,
      'device': request['device'],
      'client': i.client,
      'clientName': enrolled['clientName'],
      'realm': realm,
      'locator': locator,
      'reach': tunnel
          ? {'via': 'tunnel', 'relay': i.relay}
          : {'via': e2e ? 'e2e' : 'direct', 'address': 'https://$publicHost'},
      'admins': enrolled['admins'],
      'created': _now.toIso8601String().replaceFirst(RegExp(r'\.\d+'), ''),
      'identity': base64.encode(keys.identity.publicKey),
    };
    final bytes = tomSecretsAdmissionSignedBytes(
      tomSecretsAdmissionAnswerLabel,
      answer,
    );
    answer['mac'] = base64.encode(tomHmacSha256(base64.decode(key), bytes));
    answer['signature'] = base64.encode(
      await keys.identity.sign(bytes, tomSecretsAdmissionAnswerLabel),
    );
    final sealed = await tomSecretsAgeEncrypt(utf8.encode(jsonEncode(answer)), [
      TomSecretsAgeRecipient.hybrid(
        base64.decode(request['slotKey']! as String),
      ),
    ]);
    return {
      'op': 'owner.admission',
      'invitation': i.id,
      'client': i.client,
      'device': request['device'],
      'file': tomSecretsAgeArmor(sealed),
    };
  }

  /// Serves one redemption of invitation [id] over [channel], the device
  /// connecting from [address]. One redemption of an invitation at a time.
  Future<void> serveInvitation(
    TomSecretsHandshakeChannel channel,
    String id,
    String address, {
    Duration timeout = const Duration(seconds: 30),
  }) => _locked('invitation/$id', () async {
    await tenancy.refresh();
    final holder = _InvitationHolder(this, id, address);
    try {
      await tomSecretsInvitationServe(
        channel,
        invitation: id,
        holder: holder,
        timeout: timeout,
      );
    } on TomSecretsInvitationException catch (e) {
      tomLog.info('invitation $id: ${e.reason ?? e.failure.name}');
    }
  }, gated: false);

  /// The enrolment of [enrol] by invitation [i], the device at [address].
  Future<TomSecretsInvitationDecision> _enrol(
    TomSecretsInvitationRecord i,
    Map<String, Object?> enrol,
    String address,
  ) async {
    final device = enrol['device'];
    final platform = enrol['platform'];
    if (device is! String ||
        device.isEmpty ||
        device.length > 64 ||
        device == 'server' ||
        platform is! String) {
      return const TomSecretsInvitationDecision.refused(
        'malformed',
        'device and platform are expected',
      );
    }
    final TomSecretsApproverPublicKey approver;
    try {
      approver = TomSecretsApproverPublicKey.fromJson(
        (enrol['approverKey']! as Map).cast<String, Object?>(),
      );
      final slot = base64.decode(enrol['slotKey']! as String);
      if (slot.length != MlKem768X25519.publicKeyLength) {
        throw const FormatException('slotKey');
      }
    } on Object {
      return const TomSecretsInvitationDecision.refused(
        'malformed',
        'approverKey {ed25519, mlDsa65} and slotKey (X-Wing) are expected',
      );
    }
    final client = tenancy.clients[i.client];
    if (client == null || client.state != TomSecretsClientState.active) {
      return const TomSecretsInvitationDecision.refused(
        'policy',
        'the client is not served',
      );
    }
    final create = enrol['create'];
    TomSecretsRealmRecord realm;
    if (create is Map) {
      final storage = create['storage'] ?? 'local';
      if (i.firstRealm != null && storage != i.firstRealm) {
        return TomSecretsInvitationDecision.refused(
          'storage',
          'the owner chose ${i.firstRealm} storage for the first realm',
        );
      }
      final realmId = create['realm'] ?? 'main';
      try {
        await _createRealm(client, {
          'realm': realmId,
          'storage': storage,
          'repository': create['repository'],
          'token': create['token'],
        });
      } on TomSecretsStoreError catch (e) {
        return TomSecretsInvitationDecision.refused(switch (e.reason) {
          'policy' || 'exists' || 'token' => e.reason!,
          _ => 'storage',
        }, e.message);
      }
      realm = tenancy.realm(client.id, '$realmId')!;
    } else {
      final prepared = tenancy.realmsOf(client.id);
      if (prepared.isEmpty) {
        return const TomSecretsInvitationDecision.refused(
          'storage',
          'the owner prepared no realm: create the first one',
        );
      }
      realm = prepared.first;
    }
    final entry = {
      'device': device,
      'approverKey': approver.toJson(),
      'approverKeyId': approver.keyId,
    };
    final held = client.admins;
    final version = held == null ? 1 : int.parse('${held['version']}') + 1;
    // The server writes the admin list only here, at an invitation (the one
    // exception to admin-signed lists, protocol.md 6.19 step 7).
    final admins = <String, Object?>{
      'server': server,
      'client': client.id,
      'version': '$version',
      'admins': [
        ...?(held?['admins'] as List?)?.where(
          (a) => a is Map && a['device'] != device,
        ),
        entry,
      ],
      'writer': 'server',
      'issued': _now.toIso8601String(),
      'signatures': <Object?>[],
    };
    final redeemed = {
      'device': device,
      'platform': platform,
      'keyId': approver.keyId,
      'address': address,
      'at': _now.toIso8601String(),
      'realm': realm.id,
    };
    await secrets.delete(i.wHandle);
    await secrets.delete(i.proofKeyHandle);
    await tenancy.change(() {
      client.admins = admins;
      i
        ..state = TomSecretsInvitationState.used
        ..redeemed = redeemed
        ..ended = _now
        ..endReason = 'used';
    });
    await _audit({
      'event': 'invitation_used',
      'invitation': i.id,
      'client': client.id,
      ...redeemed,
    });
    return TomSecretsInvitationDecision.enrolled({
      'client': client.id,
      'clientName': client.name,
      'realm': realm.id,
      'storage': realm.storage.name,
      'admins': admins,
    });
  }

  // --- housekeeping ----------------------------------------------------------

  /// Drops expired nonces and uploads (an object realm's, in the bucket,
  /// past [tomSecretsObjectBlobGrace]) and ends expired invitations.
  Future<void> expire() async {
    final now = _now;
    await tenancy.database.dropNonces(now);
    await tenancy.refresh();
    for (final i in tenancy.invitations.values.toList()) {
      if (i.state == TomSecretsInvitationState.open &&
          !i.expires.isAfter(now)) {
        await _endInvitation(i, TomSecretsInvitationState.expired, 'expired');
      }
    }
    for (final MapEntry(:key, value: last) in _objectUploads.entries.toList()) {
      if (now.difference(last) > tomSecretsObjectBlobGrace) {
        _objectUploads.remove(key);
      }
      final slash = key.indexOf('/');
      final realm = tenancy.realm(
        key.substring(0, slash),
        key.substring(slash + 1),
      );
      if (realm?.storage != TomSecretsStorageKind.object) continue;
      await (_storage(realm!) as TomSecretsObjectRealmStorage)
          .dropUnreferenced();
    }
    final uploads = Directory(p.join(directory, 'uploads'));
    if (!uploads.existsSync()) return;
    for (final f in uploads.listSync(recursive: true).whereType<File>()) {
      if (now.difference(f.lastModifiedSync().toUtc()) >
          config.uploadLifetime) {
        f.deleteSync();
      }
    }
  }

  // --- watching a github realm's repository (protocol.md 6.20) -------------

  final Map<String, _HeadWatch> _watches = {};

  /// **[D]** Watches the repository of the `github` realm [realm] of
  /// [client] for heads the server did not make (parallel access): every
  /// `store.watchSeconds` while at least one watcher is registered, the
  /// branch head is asked conditionally (a `304` costs no quota), and
  /// [onMove] is called with each new head. The push to subscribed devices
  /// (protocol.md 6.17's subscribe) registers here. Answers the function
  /// that ends this watch.
  void Function() watchRealmHeads(
    String client,
    String realm,
    void Function(String head) onMove,
  ) {
    final record = tenancy.realm(client, realm);
    final clients = _githubClients;
    if (record == null ||
        record.storage != TomSecretsStorageKind.github ||
        clients == null) {
      return () {};
    }
    final key = '$client/$realm';
    final watch = _watches.putIfAbsent(key, () => _HeadWatch(record));
    watch.listeners.add(onMove);
    watch.timer ??= Timer.periodic(config.watchInterval, (_) => _pollOne(key));
    return () {
      watch.listeners.remove(onMove);
      if (watch.listeners.isEmpty) {
        watch.timer?.cancel();
        _watches.remove(key);
      }
    };
  }

  /// **[D]** Asks every watched repository for its head now (the timer's
  /// work, also for a test).
  Future<void> pollWatchedHeads() async {
    await tenancy.refresh();
    for (final key in _watches.keys.toList()) {
      await _pollOne(key);
    }
  }

  Future<void> _pollOne(String key) async {
    final watch = _watches[key];
    final clients = _githubClients;
    if (watch == null || clients == null) return;
    final token = await secrets.read(watch.realm.tokenHandle);
    if (token == null) return;
    final probe = watch.probe ??= TomSecretsGitHubHeadProbe(
      clients(token),
      watch.realm.repository!,
    );
    final head = await probe.head();
    if (head == null || head == watch.head) return;
    final first = watch.head == null;
    watch.head = head;
    if (first) return;
    for (final l in watch.listeners.toList()) {
      l(head);
    }
  }

  // --- the realm's audit and the subscriptions (protocol.md 6.17) ---------

  /// How often a subscription is pinged (`link.pingSeconds`), set by the
  /// relay before the first subscription.
  Duration pushPingEvery = const Duration(seconds: 30);

  /// **[D]** The devices' subscriptions on this instance.
  late final TomSecretsStorePush push =
      TomSecretsStorePush(server, pingEvery: pushPingEvery)
        ..onFirstOfRealm = _watchForPush
        ..expand = _expandPush;

  /// Another instance's push event, made again from its note and the
  /// storage the instances share (protocol.md 6.17).
  Future<Map<String, Object?>?> _expandPush(Map<String, Object?> note) async {
    final client = note['c'];
    final realm = note['r'];
    final vault = note['v'];
    if (client is! String || realm is! String) return null;
    await tenancy.refresh();
    final record = tenancy.realm(client, realm);
    if (record == null) return null;
    final where = {'client': client, 'realm': realm};
    switch (note['k']) {
      case 'head':
        if (vault is! String) return null;
        final head = (await _storage(record).index(vault))?.head;
        if (head == null) return null;
        final json = _headJson(head, vault);
        if (head['outside'] == true &&
            record.mode == TomSecretsRealmMode.serverOnly &&
            !record.knownOutside.contains(head['blob'])) {
          json['alert'] = 'outside_write';
        }
        return {'kind': 'head', ...where, 'head': json};
      case 'deleted' || 'devices' || 'admins':
        return {'kind': note['k'], ...where, 'vault': ?vault};
      case 'alert':
        return {
          'kind': 'alert',
          ...where,
          'alert': note['a'],
          'vault': ?vault,
          'blob': ?note['b'],
          'seen': ?note['s'],
        };
      case 'audit':
        // Records another instance appended to the realm's one chain, read
        // back from the database with the chain's head as it is now.
        final first = note['q'];
        final count = note['n'];
        if (first is! int || count is! int || count < 1) return null;
        final chain = realmAudit(client, realm);
        final records = await chain.since(
          first - 1,
          limit: count.clamp(1, TomSecretsRealmAudit.maxBatch),
        );
        if (records.isEmpty) return null;
        return {
          'kind': 'audit',
          ...where,
          'records': records,
          'auditHead': await chain.head(keys.identity, server, _now),
        };
    }
    return null;
  }

  final Map<String, TomSecretsRealmAudit> _realmAudits = {};

  /// The audit chain of [client]/[realm].
  TomSecretsRealmAudit realmAudit(String client, String realm) =>
      _realmAudits.putIfAbsent(
        '$client/$realm',
        () => TomSecretsRealmAudit(tenancy.database, directory, client, realm),
      );

  /// The client admins of [client], as the audit names them.
  List<String> _adminActors(String client) => [
    for (final a
        in (tenancy.clients[client]?.admins?['admins'] as List? ?? const []))
      if (a is Map) '${a['device']}/${a['approverKeyId']}',
  ];

  /// Records [fields] in the audit of [client]/[realm] (and, with [trail],
  /// in the store's audit trail), and hands the record with the chain's
  /// signed head to the client admins' subscriptions.
  Future<void> _realmRecord(
    String client,
    String realm,
    Map<String, Object?> fields, {
    bool trail = true,
  }) async {
    final chain = realmAudit(client, realm);
    final record = await chain.append(fields, _now);
    if (trail) {
      final actor = fields['device'] == null
          ? null
          : '${fields['device']}/${fields['keyId']}';
      await audit.record(
        target: 'realm',
        key: '$client/$realm',
        event: '${fields['event']}',
        action: fields['event'] == TomSecretsStoreAuditEvents.refused
            ? TomAuditAction.execute
            : TomAuditAction.read,
        outcome: fields['event'] == TomSecretsStoreAuditEvents.refused
            ? TomAuditOutcome.denied
            : TomAuditOutcome.succeeded,
        actor: actor,
        tenant: client,
        details: {
          for (final e in fields.entries)
            if (e.key != 'event' && e.value != null) e.key: e.value,
        },
      );
    }
    await push.raise({
      'kind': 'audit',
      'client': client,
      'realm': realm,
      'records': [record],
      'auditHead': await chain.head(keys.identity, server, _now),
    });
  }

  /// Records a refusal [e] of [op] by [device] / [keyId] from [address].
  Future<void> _refused(
    String client,
    String realm,
    String device,
    String keyId,
    String op,
    TomSecretsStoreError e,
    String? address, {
    Object? vault,
  }) async {
    if (e.kind != 'denied' && e.kind != 'not_found') return;
    try {
      await _realmRecord(client, realm, {
        'event': TomSecretsStoreAuditEvents.refused,
        'device': device,
        'keyId': keyId,
        'op': op,
        'reason': e.reason ?? e.kind,
        if (vault is String) 'vault': vault,
        'address': address,
      });
    } on Object catch (x) {
      tomLog.warn('store: a refusal was not recorded: $x');
    }
  }

  /// The devices of the list an operation changes, before it.
  Set<String>? _listsBefore(TomSecretsStoreSession s, Map<String, Object?> b) {
    final realm = tenancy.realm(s.client, s.realm);
    if (realm == null) return null;
    switch (b['op']) {
      case 'store.devices.set':
        final list = b['list'];
        final vault = list is Map ? list['vault'] : null;
        return _devicesOf(realm.deviceLists[vault]);
      case 'store.admins.set':
        return _adminActors(s.client).toSet();
    }
    return null;
  }

  static Set<String> _devicesOf(Object? list) => {
    if (list is Map)
      for (final e in (list['devices'] as List? ?? const []))
        if (e is Map) '${e['device']}',
  };

  /// What an operation leaves in the realm's audit and tells its
  /// subscribers.
  Future<void> _afterOp(
    TomSecretsStoreSession s,
    String op,
    Map<String, Object?> body,
    Map<String, Object?> answer,
    Set<String>? before,
    String? address,
  ) async {
    final who = {'device': s.device, 'keyId': s.keyId, 'address': address};
    switch (op) {
      case 'store.head':
        final heads = [
          for (final h in (answer['heads'] as List? ?? const []))
            if (h is Map) {'vault': h['vault'], 'version': h['version']},
        ];
        await _realmRecord(s.client, s.realm, {
          'event': TomSecretsStoreAuditEvents.head,
          ...who,
          'vaults': heads,
        });
      case 'store.write':
        final vault = '${answer['vault']}';
        await _realmRecord(s.client, s.realm, {
          'event': TomSecretsStoreAuditEvents.written,
          ...who,
          'vault': vault,
          'version': answer['version'],
        });
        final realm = tenancy.realm(s.client, s.realm);
        final head = realm == null
            ? null
            : (await _storage(realm).index(vault))?.head;
        await push.raise({
          'kind': 'head',
          'client': s.client,
          'realm': s.realm,
          'head': head == null
              ? {'vault': vault, 'version': answer['version']}
              : _headJson(head, vault),
        });
      case 'store.delete':
        final vault = '${body['vault']}';
        await _realmRecord(s.client, s.realm, {
          'event': TomSecretsStoreAuditEvents.deleted,
          ...who,
          'vault': vault,
        });
        await push.raise({
          'kind': 'deleted',
          'client': s.client,
          'realm': s.realm,
          'vault': vault,
        });
      case 'store.devices.set':
        final list = (body['list']! as Map).cast<String, Object?>();
        final after = _devicesOf(list);
        await _realmRecord(s.client, s.realm, {
          'event': TomSecretsStoreAuditEvents.devicesSet,
          ...who,
          'vault': list['vault'],
          'added': (after.difference(before ?? const {}).toList()..sort()),
          'removed': ((before ?? const <String>{}).difference(after).toList()
            ..sort()),
        });
        await push.raise({
          'kind': 'devices',
          'client': s.client,
          'realm': s.realm,
          'vault': list['vault'],
        });
      case 'store.admins.set':
        final after = _adminActors(s.client).toSet();
        for (final realm in tenancy.realmsOf(s.client)) {
          await _realmRecord(s.client, realm.id, {
            'event': TomSecretsStoreAuditEvents.adminsSet,
            ...who,
            'added': (after.difference(before ?? const {}).toList()..sort()),
            'removed': ((before ?? const <String>{}).difference(after).toList()
              ..sort()),
          });
          await push.raise({
            'kind': 'admins',
            'client': s.client,
            'realm': realm.id,
          });
        }
    }
  }

  /// `store.audit {from}`: the realm's audit after `from` (at most 500
  /// records) with its signed head; a client admin's session only.
  Future<Map<String, Object?>> _auditBatch(
    TomSecretsStoreSession s,
    TomSecretsRealmRecord realm,
    Map<String, Object?> body,
  ) async {
    if (!s.admin) {
      throw _denied('not_listed', 'the realm\'s audit is its client admins\'');
    }
    final from = body['from'] is int ? body['from']! as int : 0;
    final chain = realmAudit(realm.client, realm.id);
    return {
      'op': 'store.auditRecords',
      'records': await chain.since(from),
      'auditHead': await chain.head(keys.identity, server, _now),
    };
  }

  /// `store.audit.ack {upTo}`: this client admin's device holds the
  /// realm's audit up to `upTo`.
  /// [body] for a client admin's session only (the enrollment requests are
  /// the client admins', protocol.md 6.27).
  Future<Map<String, Object?>> _adminOnly(
    TomSecretsStoreSession s,
    Future<Map<String, Object?>> Function() body,
  ) {
    if (!s.admin) {
      throw _denied(
        'not_listed',
        'enrollment requests are the client admins\'',
      );
    }
    return body();
  }

  Future<Map<String, Object?>> _auditAck(
    TomSecretsStoreSession s,
    TomSecretsRealmRecord realm,
    Map<String, Object?> body,
  ) async {
    if (!s.admin) {
      throw _denied('not_listed', 'the realm\'s audit is its client admins\'');
    }
    final upTo = body['upTo'];
    if (upTo is! int || upTo < 0) throw _malformed('upTo', 'a record\'s seq');
    await realmAudit(realm.client, realm.id).acknowledge(
      '${s.device}/${s.keyId}',
      upTo,
      _adminActors(realm.client),
      _now,
    );
    return {'op': 'store.audit.acked', 'upTo': upTo};
  }

  /// **[D]** Serves [socket] as the subscription of session [s] from
  /// [address] (`GET /v1/store/subscribe`, protocol.md 6.17).
  Future<void> subscribe(
    TomWebSocketConnection socket,
    TomSecretsStoreSession s,
    String address,
  ) async {
    final realm = tenancy.realm(s.client, s.realm)!;
    final actor = '${s.device}/${s.keyId}';
    final chain = s.admin ? realmAudit(s.client, s.realm) : null;
    // The one chain every instance appends to: where it stands and how far
    // this device holds it.
    final auditSeq = await chain?.seq();
    final acknowledged = await chain?.acknowledged(actor);
    await push.serve(
      socket: socket,
      client: s.client,
      realm: s.realm,
      device: s.device,
      keyId: s.keyId,
      admin: s.admin,
      address: address,
      ends: s.expires,
      check: (vault) async {
        try {
          await tenancy.refresh();
          if (!_stillListed(s)) return false;
          if (vault == null) return true;
          final r = tenancy.realm(s.client, s.realm)!;
          return _accessTo(r, s, tomSecretsBesideOwner(vault) ?? vault) != null;
        } on Object {
          return false;
        }
      },
      hello: {
        'op': 'store.subscribed',
        'server': server,
        'client': s.client,
        'realm': s.realm,
        'mode': realm.mode.name,
        'pingSeconds': pushPingEvery.inSeconds,
        'expires': s.expires.toIso8601String(),
        if (chain != null)
          'audit': {'seq': auditSeq, 'acknowledged': acknowledged},
      },
      backlog: chain == null
          ? null
          : () async {
              final records = await chain.since(
                await chain.acknowledged(actor),
              );
              if (records.isEmpty) return null;
              return {
                'op': 'store.push',
                'kind': 'audit',
                'client': s.client,
                'realm': s.realm,
                'records': records,
                'auditHead': await chain.head(keys.identity, server, _now),
              };
            },
      onAck: chain == null
          ? null
          : (upTo) async =>
                chain.acknowledge(actor, upTo, _adminActors(s.client), _now),
    );
  }

  final Map<String, Map<String, String>> _pushedHeads = {};

  /// The head watch of a `github` realm while it has subscribers: a head
  /// the server did not make is pushed as a new head, and in server-only
  /// mode raises `outside_write` (protocol.md 6.20).
  Future<void Function()> _watchForPush(String client, String realm) async {
    final key = '$client/$realm';
    await _snapshotHeads(client, realm);
    final end = watchRealmHeads(
      client,
      realm,
      (_) => unawaited(_headsMoved(client, realm)),
    );
    // The repository's head learned now, so a commit made after the
    // device is subscribed is a move.
    await _pollOne(key);
    return () {
      end();
      _pushedHeads.remove(key);
    };
  }

  Future<Map<String, Map<String, Object?>>> _currentHeads(
    TomSecretsRealmRecord realm,
  ) async {
    final storage = _storage(realm);
    return {
      for (final vault in await storage.vaults())
        if ((await storage.index(vault))?.head case final head?)
          vault: _headJson(head, vault),
    };
  }

  Future<void> _snapshotHeads(String client, String realm) async {
    final record = tenancy.realm(client, realm);
    if (record == null || record.storage != TomSecretsStorageKind.github) {
      return;
    }
    try {
      _pushedHeads['$client/$realm'] = {
        for (final e in (await _currentHeads(record)).entries)
          e.key: '${e.value['blob']}',
      };
    } on Object catch (e) {
      tomLog.warn('store: the heads of $client/$realm were not read: $e');
    }
  }

  /// The repository of [client]/[realm] moved: each vault whose head
  /// changed is pushed (an outside write in server-only mode also noted
  /// and alerted). Also for a test.
  Future<void> pushMovedHeads(String client, String realm) =>
      _headsMoved(client, realm);

  Future<void> _headsMoved(String client, String realm) async {
    await tenancy.refresh();
    final record = tenancy.realm(client, realm);
    if (record == null) return;
    final known = _pushedHeads.putIfAbsent('$client/$realm', () => {});
    final Map<String, Map<String, Object?>> heads;
    try {
      heads = await _currentHeads(record);
    } on Object catch (e) {
      tomLog.warn('store: the heads of $client/$realm were not read: $e');
      return;
    }
    for (final e in heads.entries) {
      final blob = '${e.value['blob']}';
      if (known[e.key] == blob) continue;
      known[e.key] = blob;
      final json = e.value;
      if (json['outside'] == true &&
          record.mode == TomSecretsRealmMode.serverOnly &&
          !record.knownOutside.contains(blob)) {
        json['alert'] = 'outside_write';
        await _noteOutsideWrite(record, e.key, blob);
      }
      await push.raise({
        'kind': 'head',
        'client': client,
        'realm': realm,
        'head': json,
      });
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
      root: realm.root,
      known: () => realm.deviceLists.keys,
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

/// One invitation's side of a redemption.
final class _InvitationHolder implements TomSecretsInvitationHolder {
  _InvitationHolder(this.store, this.id, this.address);

  final TomSecretsStoreService store;
  final String id;
  final String address;

  TomSecretsInvitationRecord? get _record => store.tenancy.invitations[id];

  @override
  Future<String?> closedReason() async {
    final i = _record;
    if (i == null) return 'unknown';
    if (i.state == TomSecretsInvitationState.open &&
        !i.expires.isAfter(store._now)) {
      await store._endInvitation(
        i,
        TomSecretsInvitationState.expired,
        'expired',
      );
    }
    return i.state == TomSecretsInvitationState.open ? null : i.state.name;
  }

  @override
  Future<BigInt> w() async {
    final hex = await store.secrets.read(_record!.wHandle);
    return BigInt.parse(hex!, radix: 16);
  }

  @override
  Future<int> wrongCode() => store._wrongCode(_record!, address);

  @override
  Uint8List get identity => store.keys.identity.publicKey;

  @override
  Future<Uint8List> sign(Uint8List transcriptHash) => store.keys.identity.sign(
    transcriptHash,
    tomSecretsInvitationServerContext,
  );

  @override
  Future<TomSecretsInvitationDecision> enrol(Map<String, Object?> enrol) =>
      store._enrol(_record!, enrol, address);
}

/// One watched `github` realm.
final class _HeadWatch {
  _HeadWatch(this.realm);

  final TomSecretsRealmRecord realm;
  final List<void Function(String head)> listeners = [];
  TomSecretsGitHubHeadProbe? probe;
  Timer? timer;
  String? head;
}

/// **[D]** How a stream reached the server (protocol.md 6.22).
enum TomSecretsStreamVia {
  /// R3: through the outbound tunnel at a relay.
  tunnel,

  /// R4: through `/v1/e2e`, behind a third-party tunnel.
  e2e,
}

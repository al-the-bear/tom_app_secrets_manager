// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The tenant key service (protocol.md 6.33): a client's (a
/// tenant's) own key-encryption keys on the tsm server, used by a program
/// of another product with a workload identity the tenant trusts (Tom UAM
/// wrapping its token-signing keys, "bring your own key").
///
/// - **Keys:** AES-256 key-encryption keys at a path `<realm>/<vault>/<key>`
///   of the client, each with versions; `wrap` with the current one,
///   `unwrap` with any version that is not destroyed, `version`, `status`,
///   `rotate`. A key is `enabled`, `disabled` (revoked by the tenant,
///   re-enabled by it), `deleted` (a tombstone, its material gone) or
///   `pending` (imported, waiting for its importer's confirmation, discarded
///   after an hour).
/// - **Principals:** a request is authenticated by a workload identity the
///   tenant trusts (`key.trust.set`): an OIDC identity token of an issuer,
///   subject and audience, verified with the issuer's discovery and key set
///   (tom_core_cloud_credentials' `TomIdentityTokenCheck`; Kubernetes, Google
///   Cloud and Azure tokens are OIDC tokens too), or an AWS identity proof
///   of an account and role (`TomAwsCallerIdentityVerifier`). Only the trust
///   is stored, never a credential.
/// - **Grants:** per key and principal, `encrypt`, `decrypt`, `read` and
///   `rotate`, and `import` at a path where the principal may bring a key;
///   never deletion, export or listing. Written and revoked by the client's
///   admin devices (signed client-admin requests, protocol.md 6.18); a
///   revoked grant holds no longer from the next request.
/// - **Import:** a per-vault RSA-3072 import key; material wrapped for it
///   with CKM_RSA_AES_KEY_WRAP (tom_crypto's `TomRsaAesKeyWrap`, OAEP with
///   SHA-256), never in clear.
/// - **Audit:** every operation and refusal into the realm's audit with the
///   caller's request id, never key material.
///
/// The keys are kept in the server's sealed secret store, one record per
/// client (`keys/<client>`), the material sealed again under the record's
/// key: the server holds the tenant's keys as a key service does.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:pointycastle/export.dart' as pc;
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
import 'package:tom_crypto/tom_crypto.dart'
    show TomAead, TomRsaAesKeyWrap, TomKeyWrapException;
import 'package:http/http.dart' as http;

import 'secret_store.dart';
import 'store_service.dart' show TomSecretsStoreError;
import 'tenancy.dart';

/// The operations a grant may give.
abstract final class TomSecretsKeyOps {
  /// `key.wrap`.
  static const encrypt = 'encrypt';

  /// `key.unwrap`.
  static const decrypt = 'decrypt';

  /// `key.version`, `key.status`.
  static const read = 'read';

  /// `key.rotate`.
  static const rotate = 'rotate';

  /// `key.importKey`, `key.import`, `key.confirm`, `key.discard` at the
  /// path.
  static const import = 'import';

  /// Every operation a grant may name.
  static const all = {encrypt, decrypt, read, rotate, import};
}

/// The states of a key.
abstract final class TomSecretsKeyStates {
  /// In use.
  static const enabled = 'enabled';

  /// Revoked by the tenant; enabled again by it.
  static const disabled = 'disabled';

  /// Deleted by the tenant: a tombstone, its material gone.
  static const deleted = 'deleted';

  /// Imported, not confirmed yet.
  static const pending = 'pending';
}

/// The error kinds of the key service (protocol.md 6.33).
abstract final class TomSecretsKeyErrors {
  /// The key is disabled (revoked by the tenant): fatal for the caller.
  static const disabled = 'key_disabled';

  /// The key is deleted: fatal.
  static const deleted = 'key_deleted';

  /// The key is imported and not confirmed yet.
  static const pending = 'key_pending';

  /// No trust, no grant, or a token refused.
  static const notAuthorized = 'not_authorized';

  /// A request that cannot be read.
  static const invalidInput = 'invalid_input';

  /// No such key.
  static const notFound = 'not_found';

  /// Try again (the issuer's key set, STS, the store).
  static const unavailable = 'unavailable';
}

/// A tenant's trust in a workload identity: who may be a principal.
final class TomSecretsKeyTrust {
  /// The trust [id] of [kind] (`oidc` or `aws`).
  const TomSecretsKeyTrust({
    required this.id,
    required this.kind,
    this.issuer,
    this.subject,
    this.audience,
    this.account,
    this.role,
  });

  /// Its id: the principal a grant names.
  final String id;

  /// `oidc` or `aws`.
  final String kind;

  /// `oidc`: the issuer, the subject (`sub`) and the audience accepted.
  final String? issuer;

  /// See [issuer].
  final String? subject;

  /// See [issuer].
  final String? audience;

  /// `aws`: the account and the role (`arn:aws:iam::<account>:role/<name>`).
  final String? account;

  /// See [account].
  final String? role;

  static final RegExp _id = RegExp(r'^[a-z0-9][a-z0-9._-]{0,63}$');

  /// From its JSON; throws [TomSecretsStoreError] `invalid_input`.
  factory TomSecretsKeyTrust.fromJson(Map<String, Object?> json) {
    String text(String name) => switch (json[name]) {
      final String v when v.isNotEmpty && v.length <= 512 => v,
      _ => throw TomSecretsKeyService.invalid('trust', 'a trust names $name'),
    };
    final id = text('id');
    if (!_id.hasMatch(id)) {
      throw TomSecretsKeyService.invalid(
        'trust',
        'a trust id: [a-z0-9][a-z0-9._-]{0,63}',
      );
    }
    return switch (json['kind']) {
      'oidc' => TomSecretsKeyTrust(
        id: id,
        kind: 'oidc',
        issuer: _httpsIssuer(text('issuer')),
        subject: text('subject'),
        audience: text('audience'),
      ),
      'aws' => TomSecretsKeyTrust(
        id: id,
        kind: 'aws',
        account: text('account'),
        role: text('role'),
      ),
      _ => throw TomSecretsKeyService.invalid('trust', 'kind oidc or aws'),
    };
  }

  static String _httpsIssuer(String issuer) {
    final uri = Uri.tryParse(issuer);
    if (uri == null ||
        !uri.hasAuthority ||
        !(uri.scheme == 'https' ||
            (uri.scheme == 'http' &&
                (uri.host == '127.0.0.1' || uri.host == 'localhost')))) {
      throw TomSecretsKeyService.invalid(
        'trust',
        'an issuer is an https URL (http only on loopback)',
      );
    }
    return issuer;
  }

  /// Its JSON.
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

/// How a request proves its principal: the `Authorization` header.
typedef TomSecretsKeyCredential = ({String scheme, String value});

/// A request of the key service, authenticated or not yet.
final class TomSecretsKeyService {
  /// The key service of the clients of [tenancy], kept in [secrets];
  /// [record] writes into a realm's audit; [serverId] is what an AWS
  /// identity proof must name (the server's identity fingerprint).
  TomSecretsKeyService({
    required this.secrets,
    required this.tenancy,
    required this.record,
    required this.serverId,
    required DateTime Function() clock,
    http.Client? httpClient,
    this.awsRegions = const {'us-east-1'},
    this.awsEndpoints,
    this.rsaBits = 3072,
    this.pendingLifetime = const Duration(hours: 1),
  }) : _clock = clock,
       _http = httpClient ?? http.Client();

  /// Where the records are kept.
  final TomSecretsServerSecretStore secrets;

  /// The clients and realms.
  final TomSecretsTenancy tenancy;

  /// Writes [fields] into the audit of [client]/[realm].
  final Future<void> Function(
    String client,
    String realm,
    Map<String, Object?> fields,
  )
  record;

  /// The id an AWS identity proof names.
  final String serverId;

  /// The STS regions an AWS identity proof may be signed for.
  final Set<String> awsRegions;

  /// The STS endpoints an AWS identity proof may name and is sent to; null:
  /// the [awsRegions]' own.
  final Set<Uri>? awsEndpoints;

  /// The import keys' size.
  final int rsaBits;

  /// How long an imported key waits for its confirmation.
  final Duration pendingLifetime;

  final DateTime Function() _clock;
  final http.Client _http;
  final Map<String, Future<void>> _locks = {};
  final Map<String, TomJsonWebKeySet> _keySets = {};
  late final TomWorkloadReplayGuard _replay = TomMemoryWorkloadReplayGuard(
    clock: _clock,
  );
  final Random _random = Random.secure();

  /// The largest data key [wrap] takes.
  static const int maxPlaintext = 4096;

  /// The default key name in a vault.
  static const String defaultKey = 'tenant-key';

  static final RegExp _segment = RegExp(r'^[a-z0-9][a-z0-9._-]{0,63}$');
  static final RegExp _requestId = RegExp(r'^[\x21-\x7e]{1,128}$');
  static const _aead = TomAead.aes256Gcm;
  static const _magic = [0x54, 0x4b, 0x31]; // "TK1"

  DateTime get _now => _clock().toUtc();

  /// A refusal `invalid_input` for [reason].
  static TomSecretsStoreError invalid(String reason, String message) =>
      TomSecretsStoreError(
        400,
        TomSecretsKeyErrors.invalidInput,
        message,
        reason: reason,
      );

  static TomSecretsStoreError _notAuthorized(String reason, String message) =>
      TomSecretsStoreError(
        403,
        TomSecretsKeyErrors.notAuthorized,
        message,
        reason: reason,
      );

  static const TomSecretsStoreError _notFound = TomSecretsStoreError(
    404,
    TomSecretsKeyErrors.notFound,
    'no such key',
    reason: 'key',
  );

  Future<T> _locked<T>(String client, Future<T> Function() body) {
    final before = _locks[client] ?? Future<void>.value();
    final result = before.then((_) => body());
    _locks[client] = result.then((_) {}, onError: (_) {});
    return result;
  }

  // ── The record ─────────────────────────────────────────────────────────

  static String _handle(String client) => 'keys/$client';

  /// The client's record: `{trusts, keys, grants, importKeys}`; pending
  /// keys past their hour dropped (answered in [discarded]).
  Future<Map<String, Object?>> _read(
    String client, [
    List<String>? discarded,
  ]) async {
    final text = await secrets.read(_handle(client));
    final record = text == null
        ? <String, Object?>{}
        : (jsonDecode(text) as Map).cast<String, Object?>();
    for (final k in const ['trusts', 'keys', 'grants', 'importKeys']) {
      record[k] = ((record[k] as Map?) ?? {}).cast<String, Object?>();
    }
    final keys = record['keys']! as Map<String, Object?>;
    final now = _now;
    for (final path in keys.keys.toList()) {
      final key = keys[path]! as Map;
      if (key['state'] == TomSecretsKeyStates.pending &&
          !DateTime.parse(
            '${key['pendingSince']}',
          ).add(pendingLifetime).isAfter(now)) {
        keys.remove(path);
        discarded?.add(path);
      }
    }
    return record;
  }

  Future<void> _write(String client, Map<String, Object?> record) =>
      secrets.write(_handle(client), jsonEncode(record));

  /// `<realm>/<vault>/<key>` of [body]'s `key` (a vault `<realm>/<vault>`
  /// takes the default key name when [vaultAllowed]); the realm must exist.
  ({String realm, String vault, String key, String path}) _path(
    String client,
    Object? text, {
    bool vaultAllowed = false,
  }) {
    if (text is! String) throw invalid('key', 'a request names its key');
    final parts = text.split('/');
    if (parts.length == 2 && vaultAllowed) parts.add(defaultKey);
    if (parts.length != 3 || parts.any((p) => !_segment.hasMatch(p))) {
      throw invalid('key', 'a key path: <realm>/<vault>/<key>');
    }
    if (tenancy.realm(client, parts[0]) == null) throw _notFound;
    return (
      realm: parts[0],
      vault: parts[1],
      key: parts[2],
      path: parts.join('/'),
    );
  }

  String? _requestIdOf(Map<String, Object?> body, String? header) {
    final id = header ?? body['requestId'];
    if (id == null) return null;
    if (id is! String || !_requestId.hasMatch(id)) {
      throw invalid('requestId', 'a request id: 1-128 printable characters');
    }
    return id;
  }

  // ── Principals ─────────────────────────────────────────────────────────

  /// `POST /v1/keys`: [body] `{op, client, key, ...}` from a principal
  /// proving itself with [credential] (`Bearer` with an OIDC token, or
  /// `TSM-AWS` with an AWS identity proof); [requestIdHeader] the caller's request id (`X-Request-Id`),
  /// else `body.requestId`. Throws [TomSecretsStoreError].
  Future<Map<String, Object?>> request(
    Map<String, Object?> body, {
    required TomSecretsKeyCredential? credential,
    String? requestIdHeader,
    String? address,
  }) async {
    final op = body['op'];
    final clientId = body['client'];
    if (op is! String || !op.startsWith('key.')) {
      throw invalid('op', 'a key service operation key.*');
    }
    if (clientId is! String) throw invalid('client', 'no client named');
    final requestId = _requestIdOf(body, requestIdHeader);
    await tenancy.refresh();
    final client = tenancy.clients[clientId];
    if (client == null || client.state != TomSecretsClientState.active) {
      throw _notAuthorized('client', 'no such active client');
    }
    final vaultOps = op == 'key.importKey' || op == 'key.import';
    final path = _path(clientId, body['key'], vaultAllowed: vaultOps);
    String principal = '-';
    try {
      final stored = await _read(clientId);
      principal = await _principal(
        stored['trusts']! as Map<String, Object?>,
        credential,
      );
      final answer = await _locked(
        clientId,
        () => _principalOp(clientId, path, op, principal, body),
      );
      await record(clientId, path.realm, {
        'event': 'key_${op.substring(4)}',
        'key': path.path,
        'principal': principal,
        'requestId': ?requestId,
        'version': ?answer['version'],
        'address': ?address,
      });
      return {'op': 'key.answer', 'requestId': ?requestId, ...answer};
    } on TomSecretsStoreError catch (e) {
      await record(clientId, path.realm, {
        'event': 'key_refused',
        'op': op,
        'key': path.path,
        'principal': principal,
        'requestId': ?requestId,
        'kind': e.kind,
        'reason': ?e.reason,
        'address': ?address,
      });
      rethrow;
    }
  }

  /// The trust [credential] proves, by its id. Throws `not_authorized`
  /// (no credential, refused) or `unavailable` (the issuer or STS).
  Future<String> _principal(
    Map<String, Object?> trusts,
    TomSecretsKeyCredential? credential,
  ) async {
    if (credential == null) {
      throw _notAuthorized('credential', 'no workload identity given');
    }
    final all = [
      for (final t in trusts.values)
        TomSecretsKeyTrust.fromJson((t! as Map).cast()),
    ];
    try {
      switch (credential.scheme.toLowerCase()) {
        case 'bearer':
          final unverified = _claimsOf(credential.value);
          final candidates = [
            for (final t in all)
              if (t.kind == 'oidc' &&
                  t.issuer == unverified['iss'] &&
                  t.subject == unverified['sub'])
                t,
          ];
          if (candidates.isEmpty) {
            throw _notAuthorized(
              'trust',
              'the tenant trusts no such issuer and subject',
            );
          }
          for (final t in candidates) {
            final check = TomIdentityTokenCheck(
              platform: 'oidc',
              keys: _keySets.putIfAbsent(
                t.issuer!,
                () => TomJsonWebKeySet.discover(
                  t.issuer!,
                  httpClient: _http,
                  clock: _clock,
                ),
              ),
              issuers: {t.issuer!},
              audiences: {t.audience!},
              clock: _clock,
            );
            try {
              final claims = await check.verify(credential.value);
              if (claims['sub'] == t.subject) return t.id;
            } on TomWorkloadIdentityException catch (e) {
              if (e.isTransient) rethrow;
              if (candidates.length == 1) rethrow;
            }
          }
          throw _notAuthorized('token', 'the token is refused');
        case 'tsm-aws':
          final identity = await TomAwsCallerIdentityVerifier(
            serverId: serverId,
            regions: awsRegions,
            endpoints: awsEndpoints,
            replayGuard: _replay,
            httpClient: _http,
            clock: _clock,
          ).verify(credential.value);
          for (final t in all) {
            if (t.kind == 'aws' &&
                t.account == identity.account &&
                t.role == identity.attributes['roleArn']) {
              return t.id;
            }
          }
          throw _notAuthorized('trust', 'the tenant trusts no such role');
        default:
          throw _notAuthorized(
            'credential',
            'Authorization: Bearer <token> or TSM-AWS <proof>',
          );
      }
    } on TomWorkloadIdentityException catch (e) {
      if (e.isTransient) {
        throw TomSecretsStoreError(
          503,
          TomSecretsKeyErrors.unavailable,
          'the identity cannot be checked now: ${e.defaultUserMessage}',
          reason: 'identity',
        );
      }
      throw _notAuthorized(
        'token',
        'the identity is refused (${e.parameters?['reason'] ?? 'refused'})',
      );
    }
  }

  static Map<String, Object?> _claimsOf(String token) {
    final parts = token.split('.');
    if (parts.length != 3) throw _notAuthorized('token', 'the token is no JWT');
    try {
      return (jsonDecode(
                utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
              )
              as Map)
          .cast<String, Object?>();
    } on Object {
      throw _notAuthorized('token', 'the token cannot be read');
    }
  }

  static const Map<String, String> _needs = {
    'key.wrap': TomSecretsKeyOps.encrypt,
    'key.unwrap': TomSecretsKeyOps.decrypt,
    'key.version': TomSecretsKeyOps.read,
    'key.status': TomSecretsKeyOps.read,
    'key.rotate': TomSecretsKeyOps.rotate,
    'key.importKey': TomSecretsKeyOps.import,
    'key.import': TomSecretsKeyOps.import,
    'key.confirm': TomSecretsKeyOps.import,
    'key.discard': TomSecretsKeyOps.import,
  };

  Future<Map<String, Object?>> _principalOp(
    String client,
    ({String realm, String vault, String key, String path}) path,
    String op,
    String principal,
    Map<String, Object?> body,
  ) async {
    final need = _needs[op];
    if (need == null) {
      throw invalid('op', 'no key service operation $op');
    }
    final discarded = <String>[];
    final record = await _read(client, discarded);
    // A pending import past its hour is gone for good.
    if (discarded.isNotEmpty) await _write(client, record);
    final grants =
        ((record['grants']! as Map<String, Object?>)[path.path] as Map?) ??
        const {};
    final ops = ((grants[principal] as List?) ?? const []).cast<String>();
    if (!ops.contains(need)) {
      throw _notAuthorized('grant', 'no grant of $need on this key');
    }
    final keys = record['keys']! as Map<String, Object?>;
    switch (op) {
      case 'key.importKey':
        return _importKey(client, record, path);
      case 'key.import':
        return _import(client, record, path, principal, body);
    }
    final key = (keys[path.path] as Map?)?.cast<String, Object?>();
    if (key == null) throw _notFound;
    final state = key['state'];
    switch (op) {
      case 'key.status':
        return {'key': path.path, 'state': _publicState(state)};
      case 'key.version':
        return _versionOf(path.path, key);
      case 'key.confirm' || 'key.discard':
        if (state != TomSecretsKeyStates.pending ||
            key['importedBy'] != principal) {
          throw TomSecretsStoreError(
            409,
            TomSecretsKeyErrors.invalidInput,
            'no pending import of this principal at this path',
            reason: 'pending',
          );
        }
        if (op == 'key.discard') {
          keys.remove(path.path);
          await _write(client, record);
          return {'key': path.path, 'discarded': true};
        }
        key
          ..['state'] = TomSecretsKeyStates.enabled
          ..remove('pendingSince');
        await _write(client, record);
        return {'key': path.path, 'state': TomSecretsKeyStates.enabled};
    }
    _usable(state);
    switch (op) {
      case 'key.wrap':
        return _wrap(path.path, key, body);
      case 'key.unwrap':
        return _unwrap(path.path, key, body);
      case 'key.rotate':
        final version = _rotate(key);
        await _write(client, record);
        return {'key': path.path, 'version': version, 'current': version};
    }
    throw invalid('op', 'no key service operation $op');
  }

  /// `pending` reads as what Tom UAM's status knows: not usable yet.
  static String _publicState(Object? state) => '$state';

  static void _usable(Object? state) {
    switch (state) {
      case TomSecretsKeyStates.enabled:
        return;
      case TomSecretsKeyStates.disabled:
        throw const TomSecretsStoreError(
          403,
          TomSecretsKeyErrors.disabled,
          'the key is disabled (revoked by its tenant)',
          reason: 'disabled',
        );
      case TomSecretsKeyStates.deleted:
        throw const TomSecretsStoreError(
          410,
          TomSecretsKeyErrors.deleted,
          'the key is deleted',
          reason: 'deleted',
        );
      case TomSecretsKeyStates.pending:
        throw const TomSecretsStoreError(
          409,
          TomSecretsKeyErrors.pending,
          'the key is imported and not confirmed yet',
          reason: 'pending',
        );
    }
    throw const TomSecretsStoreError(
      500,
      TomSecretsKeyErrors.unavailable,
      'the key cannot be read',
    );
  }

  Map<String, Object?> _versionOf(String path, Map<String, Object?> key) => {
    'key': path,
    'state': key['state'],
    'current': key['current'],
    'versions': [
      for (final MapEntry(key: v, :value)
          in ((key['versions'] as Map?) ?? const {}).entries)
        {
          'version': int.parse('$v'),
          'created': (value as Map)['created'],
          'state': value['material'] == null ? 'destroyed' : 'enabled',
        },
    ]..sort((a, b) => (a['version']! as int).compareTo(b['version']! as int)),
    'created': key['created'],
    'updated': key['updated'],
  };

  Uint8List _material(Map<String, Object?> key, int version) {
    final v = ((key['versions'] as Map?) ?? const {})['$version'] as Map?;
    final text = v?['material'];
    if (text is! String) {
      throw invalid('version', 'the key has no version $version to use');
    }
    return base64.decode(text);
  }

  Map<String, Object?> _wrap(
    String path,
    Map<String, Object?> key,
    Map<String, Object?> body,
  ) {
    final plain = _bytes(body['plaintext'], 'plaintext');
    if (plain.isEmpty || plain.length > maxPlaintext) {
      throw invalid('plaintext', 'a plaintext of 1 to $maxPlaintext bytes');
    }
    final version = key['current']! as int;
    final material = _material(key, version);
    try {
      final header = _header(version);
      final sealed = _aead.sealCombined(
        material,
        plain,
        aad: _aad(path, header),
      );
      return {
        'key': path,
        'version': version,
        'ciphertext': base64.encode([...header, ...sealed]),
      };
    } finally {
      material.fillRange(0, material.length, 0);
    }
  }

  Map<String, Object?> _unwrap(
    String path,
    Map<String, Object?> key,
    Map<String, Object?> body,
  ) {
    final blob = _bytes(body['ciphertext'], 'ciphertext');
    if (blob.length < 7 + 28 ||
        blob[0] != _magic[0] ||
        blob[1] != _magic[1] ||
        blob[2] != _magic[2]) {
      throw invalid('ciphertext', 'not a ciphertext of this key service');
    }
    final header = blob.sublist(0, 7);
    final version = ByteData.sublistView(header).getUint32(3);
    final material = _material(key, version);
    try {
      final plain = _aead.openCombined(
        material,
        blob.sublist(7),
        aad: _aad(path, header),
      );
      return {
        'key': path,
        'version': version,
        'plaintext': base64.encode(plain),
      };
    } on Object catch (e) {
      if (e is TomSecretsStoreError) rethrow;
      throw invalid('ciphertext', 'the ciphertext is not this key\'s');
    } finally {
      material.fillRange(0, material.length, 0);
    }
  }

  static Uint8List _header(int version) {
    final h = Uint8List(7)..setRange(0, 3, _magic);
    ByteData.sublistView(h).setUint32(3, version);
    return h;
  }

  static List<int> _aad(String path, List<int> header) => [
    ...utf8.encode('tsm-key-v1 $path '),
    ...header,
  ];

  static Uint8List _bytes(Object? text, String name) {
    if (text is! String) throw invalid(name, 'no $name (base64)');
    try {
      return base64.decode(text);
    } on FormatException {
      throw invalid(name, '$name is no base64');
    }
  }

  Uint8List _fresh(int length) => Uint8List.fromList([
    for (var i = 0; i < length; i++) _random.nextInt(256),
  ]);

  int _rotate(Map<String, Object?> key, [List<int>? material]) {
    final versions = ((key['versions'] as Map?) ?? {}).cast<String, Object?>();
    final next = versions.isEmpty
        ? 1
        : versions.keys.map(int.parse).reduce(max) + 1;
    versions['$next'] = {
      'created': _now.toIso8601String(),
      'material': base64.encode(material ?? _fresh(32)),
    };
    key
      ..['versions'] = versions
      ..['current'] = next
      ..['updated'] = _now.toIso8601String();
    return next;
  }

  Map<String, Object?> _newKey({List<int>? material, String? importedBy}) {
    final key = <String, Object?>{
      'state': importedBy == null
          ? TomSecretsKeyStates.enabled
          : TomSecretsKeyStates.pending,
      'created': _now.toIso8601String(),
      'importedBy': ?importedBy,
      if (importedBy != null) 'pendingSince': _now.toIso8601String(),
    };
    _rotate(key, material);
    return key;
  }

  // ── Import ─────────────────────────────────────────────────────────────

  Future<Map<String, Object?>> _importKey(
    String client,
    Map<String, Object?> record,
    ({String realm, String vault, String key, String path}) path,
  ) async {
    final vault = '${path.realm}/${path.vault}';
    final all = record['importKeys']! as Map<String, Object?>;
    var entry = (all[vault] as Map?)?.cast<String, Object?>();
    if (entry == null) {
      entry = _makeImportKey();
      all[vault] = entry;
      await _write(client, record);
    }
    return {
      'vault': vault,
      'kid': entry['kid'],
      'algorithm': 'CKM_RSA_AES_KEY_WRAP',
      'oaepHash': 'sha256',
      'jwk': {
        'kty': 'RSA',
        'kid': entry['kid'],
        'alg': 'RSA-OAEP-256',
        'use': 'enc',
        'n': entry['n'],
        'e': entry['e'],
      },
    };
  }

  Map<String, Object?> _makeImportKey() {
    final generator = pc.RSAKeyGenerator()
      ..init(
        pc.ParametersWithRandom(
          pc.RSAKeyGeneratorParameters(BigInt.from(65537), rsaBits, 64),
          pc.FortunaRandom()..seed(pc.KeyParameter(_fresh(32))),
        ),
      );
    final pair = generator.generateKeyPair();
    final public = pair.publicKey;
    final private = pair.privateKey;
    final n = _b64u(_big(public.modulus!));
    return {
      'kid': sha256.convert(utf8.encode(n)).toString().substring(0, 16),
      'created': _now.toIso8601String(),
      'n': n,
      'e': _b64u(_big(public.exponent!)),
      'd': _b64u(_big(private.privateExponent!)),
      'p': _b64u(_big(private.p!)),
      'q': _b64u(_big(private.q!)),
    };
  }

  static String _b64u(List<int> b) => base64Url.encode(b).replaceAll('=', '');

  static BigInt _unb64u(Object? s) {
    var v = BigInt.zero;
    for (final b in base64Url.decode(base64Url.normalize('$s'))) {
      v = (v << 8) | BigInt.from(b);
    }
    return v;
  }

  static Uint8List _big(BigInt v) {
    var hex = v.toRadixString(16);
    if (hex.length.isOdd) hex = '0$hex';
    return Uint8List.fromList([
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ]);
  }

  Future<Map<String, Object?>> _import(
    String client,
    Map<String, Object?> record,
    ({String realm, String vault, String key, String path}) path,
    String principal,
    Map<String, Object?> body,
  ) async {
    final vault = '${path.realm}/${path.vault}';
    final entry = ((record['importKeys']! as Map)[vault] as Map?)
        ?.cast<String, Object?>();
    if (entry == null || body['kid'] != entry['kid']) {
      throw invalid('kid', 'fetch the vault\'s import key first (kid)');
    }
    final keys = record['keys']! as Map<String, Object?>;
    if (keys.containsKey(path.path)) {
      throw const TomSecretsStoreError(
        409,
        TomSecretsKeyErrors.invalidInput,
        'a key is at this path already',
        reason: 'exists',
      );
    }
    final wrapped = _bytes(body['wrapped'], 'wrapped');
    final private = pc.RSAPrivateKey(
      _unb64u(entry['n']),
      _unb64u(entry['d']),
      _unb64u(entry['p']),
      _unb64u(entry['q']),
    );
    final Uint8List material;
    try {
      material = TomRsaAesKeyWrap.unwrap(private, wrapped);
    } on TomKeyWrapException {
      throw invalid('wrapped', 'the material is not wrapped for this key');
    }
    try {
      if (material.length != 32) {
        throw invalid('wrapped', 'the material is no AES-256 key (32 bytes)');
      }
      keys[path.path] = _newKey(material: material, importedBy: principal);
    } finally {
      material.fillRange(0, material.length, 0);
    }
    await _write(client, record);
    return {
      'key': path.path,
      'state': TomSecretsKeyStates.pending,
      'version': 1,
      'expires': _now.add(pendingLifetime).toIso8601String(),
    };
  }

  // ── The tenant ─────────────────────────────────────────────────────────

  /// A client-admin request `key.*` (protocol.md 6.18, 6.33) of [device]
  /// / [keyId] in [client]: `key.list`, `key.create`, `key.disable`,
  /// `key.enable`, `key.delete {key, confirm}`, `key.rotate`,
  /// `key.trust.set {trust}`, `key.trust.remove {id}`, `key.grant.set
  /// {key, principal, ops}`, `key.grant.revoke {key, principal}`.
  Future<Map<String, Object?>> admin(
    String client,
    String device,
    String keyId,
    Map<String, Object?> body,
  ) async {
    final op = '${body['op']}';
    final requestId = _requestIdOf(body, null);
    return _locked(client, () async {
      final discarded = <String>[];
      final record = await _read(client, discarded);
      final keys = record['keys']! as Map<String, Object?>;
      final grants = record['grants']! as Map<String, Object?>;
      final trusts = record['trusts']! as Map<String, Object?>;
      String? realm;
      Map<String, Object?> answer;
      Map<String, Object?> audit = {};
      switch (op) {
        case 'key.list':
          await _write(client, record);
          return {
            'op': 'key.listed',
            'keys': [
              for (final MapEntry(key: path, :value) in keys.entries)
                {
                  ..._versionOf(path, (value! as Map).cast()),
                  'grants': grants[path] ?? const {},
                },
            ],
            'trusts': trusts.values.toList(),
          };
        case 'key.trust.set':
          final trust = TomSecretsKeyTrust.fromJson(
            ((body['trust'] as Map?) ?? const {}).cast(),
          );
          trusts[trust.id] = trust.toJson();
          answer = {'trust': trust.toJson()};
          audit = {'trust': trust.id};
        case 'key.trust.remove':
          final id = body['id'];
          if (id is! String || trusts.remove(id) == null) {
            throw invalid('trust', 'no such trust');
          }
          // Its grants go with it.
          for (final g in grants.values) {
            (g! as Map).remove(id);
          }
          answer = {'removed': id};
          audit = {'trust': id};
        default:
          final path = _path(client, body['key']);
          realm = path.realm;
          audit = {'key': path.path};
          answer = await _adminKeyOp(
            client,
            op,
            path,
            keys,
            grants,
            trusts,
            body,
            audit,
          );
      }
      await _write(client, record);
      final realms = realm != null
          ? [realm]
          : [for (final r in tenancy.realmsOf(client)) r.id];
      for (final r in realms) {
        await this.record(client, r, {
          'event': 'key_admin_${op.substring(4).replaceAll('.', '_')}',
          'device': device,
          'keyId': keyId,
          'requestId': ?requestId,
          ...audit,
        });
      }
      return {'op': 'key.done', ...answer};
    });
  }

  Future<Map<String, Object?>> _adminKeyOp(
    String client,
    String op,
    ({String realm, String vault, String key, String path}) path,
    Map<String, Object?> keys,
    Map<String, Object?> grants,
    Map<String, Object?> trusts,
    Map<String, Object?> body,
    Map<String, Object?> audit,
  ) async {
    Map<String, Object?> key() {
      final k = (keys[path.path] as Map?)?.cast<String, Object?>();
      if (k == null) throw _notFound;
      return k;
    }

    switch (op) {
      case 'key.create':
        if (keys.containsKey(path.path)) {
          throw const TomSecretsStoreError(
            409,
            TomSecretsKeyErrors.invalidInput,
            'a key is at this path already',
            reason: 'exists',
          );
        }
        keys[path.path] = _newKey();
        return _versionOf(path.path, key());
      case 'key.disable' || 'key.enable':
        final k = key();
        final state = k['state'];
        if (state == TomSecretsKeyStates.deleted ||
            state == TomSecretsKeyStates.pending) {
          throw TomSecretsStoreError(
            409,
            TomSecretsKeyErrors.invalidInput,
            'a $state key is not ${op == 'key.enable' ? 'enabled' : 'disabled'}',
            reason: '$state',
          );
        }
        k
          ..['state'] = op == 'key.enable'
              ? TomSecretsKeyStates.enabled
              : TomSecretsKeyStates.disabled
          ..['updated'] = _now.toIso8601String();
        return {'key': path.path, 'state': k['state']};
      case 'key.delete':
        // Only by the tenant, confirmed: the request names the path again.
        if (body['confirm'] != path.path) {
          throw invalid('confirm', 'confirm names the key path again');
        }
        final k = key();
        for (final v in ((k['versions'] as Map?) ?? const {}).values) {
          (v as Map).remove('material');
        }
        k
          ..['state'] = TomSecretsKeyStates.deleted
          ..['deleted'] = _now.toIso8601String()
          ..['updated'] = _now.toIso8601String();
        // The grants stay, so a caller is told the key is deleted.
        return {'key': path.path, 'state': TomSecretsKeyStates.deleted};
      case 'key.rotate':
        final k = key();
        _usable(k['state']);
        final version = _rotate(k);
        audit['version'] = version;
        return {'key': path.path, 'version': version, 'current': version};
      case 'key.grant.set':
        final principal = body['principal'];
        final ops = body['ops'];
        if (principal is! String || !trusts.containsKey(principal)) {
          throw invalid('principal', 'a grant names a trust of the tenant');
        }
        if (ops is! List ||
            ops.isEmpty ||
            ops.any((o) => !TomSecretsKeyOps.all.contains(o))) {
          throw invalid('ops', 'ops among ${TomSecretsKeyOps.all.join(', ')}');
        }
        final forKey = ((grants[path.path] as Map?) ?? {})
            .cast<String, Object?>();
        forKey[principal] = ops.cast<String>().toSet().toList()..sort();
        grants[path.path] = forKey;
        audit
          ..['principal'] = principal
          ..['ops'] = forKey[principal];
        return {
          'key': path.path,
          'principal': principal,
          'ops': forKey[principal],
        };
      case 'key.grant.revoke':
        final principal = body['principal'];
        final forKey = (grants[path.path] as Map?)?.cast<String, Object?>();
        if (principal is! String || forKey?.remove(principal) == null) {
          throw invalid('principal', 'no grant of this principal on the key');
        }
        if (forKey!.isEmpty) grants.remove(path.path);
        audit['principal'] = principal;
        return {'key': path.path, 'revoked': principal};
    }
    throw TomSecretsStoreError(
      400,
      'unsupported',
      'no client-admin request $op',
      details: {'op': op},
    );
  }
}

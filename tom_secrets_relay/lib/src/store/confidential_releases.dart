// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The tsm server as a releasing party of a confidential server's
/// slot key (security.md, A confidential VM (M2); protocol.md 6.11): a
/// server on a confidential VM restarts unattended when no approver device
/// is reachable.
///
/// - **The escrow:** a client admin writes a server's expectation with its
///   escrowed slot key into one of the client's realms
///   (`confidential.set {realm, host, expectation}`, a signed client-admin
///   request); kept in the server's sealed secret store, one record per
///   client (`confidential/<client>`), never answered back
///   (`confidential.get` answers what is expected, `escrowed` only);
///   `confidential.remove` deletes it.
/// - **The release:** the confidential server asks a single-use challenge
///   (`POST /v1/confidential/challenge`), binds it with the server's
///   fingerprint into its evidence in place of an approval link's handshake
///   hash, and sends its release request (`POST /v1/confidential/release`):
///   the same check an approver runs (`tom_secrets_attestation`'s
///   `tomSecretsCheckConfidentialRequest`: the evidence, the expected
///   measurement and version, the platform's collateral), then the slot key
///   sealed to the guest's one-time key.
/// - **The audit:** every escrow written or removed, every release and every
///   refusal goes into the realm's audit, never the key.
///
/// The trade-off (security.md): whoever controls the tsm server (its owner,
/// root on its host, its secret store's key) can release the slot key to a
/// VM of the expected image, as an approver device can.
library;

import 'dart:convert';
import 'dart:math';

import 'package:tom_secrets_age/tom_secrets_age.dart';
import 'package:tom_secrets_attestation/release.dart';
import 'package:tom_secrets_attestation/tom_secrets_attestation.dart';

import 'secret_store.dart';
import 'store_config.dart';
import 'store_service.dart' show TomSecretsStoreError;
import 'tenancy.dart';

/// A confidential release record of the audit: [client], [realm] and its
/// fields.
typedef TomSecretsConfidentialAudit = Future<void> Function(
  String client,
  String realm,
  Map<String, Object?> fields,
);

/// The tsm server's confidential releases.
final class TomSecretsConfidentialReleases {
  /// The releases of the server [serverId] (its identity's fingerprint),
  /// kept in [secrets], the clients' realms read from [tenancy], checked
  /// against [config], recorded with [record].
  TomSecretsConfidentialReleases({
    required this.secrets,
    required this.tenancy,
    required this.serverId,
    required this.config,
    required this.record,
    DateTime Function()? clock,
    this.challengeLifetime = const Duration(minutes: 2),
    this.maxChallenges = 1000,
  }) : _clock = clock ?? DateTime.now;

  /// The sealed secret store.
  final TomSecretsServerSecretStore secrets;

  /// The clients and their realms.
  final TomSecretsTenancy tenancy;

  /// This server's fingerprint, bound into every release.
  final String serverId;

  /// The services and roots the evidence is checked against.
  final TomSecretsConfidentialReleaseConfig config;

  /// The realm's audit.
  final TomSecretsConfidentialAudit record;

  /// How long a challenge holds.
  final Duration challengeLifetime;

  /// The most challenges open at once.
  final int maxChallenges;

  final DateTime Function() _clock;
  final _random = Random.secure();
  final Map<String, DateTime> _challenges = {};

  late final TomSecretsAmdKds _kds = TomSecretsAmdKds(base: config.kds);
  late final TomSecretsIntelPcs _pcs = TomSecretsIntelPcs(
    base: config.pcs,
    rootCrl: config.pcsRootCrl,
  );

  DateTime get _now => _clock().toUtc();

  static String _recordKey(String client) => 'confidential/$client';

  Future<Map<String, Object?>> _read(String client) async {
    final text = await secrets.read(_recordKey(client));
    if (text == null) return {};
    return (jsonDecode(text) as Map).cast();
  }

  Future<void> _write(String client, Map<String, Object?> entries) =>
      entries.isEmpty
      ? secrets.delete(_recordKey(client))
      : secrets.write(_recordKey(client), jsonEncode(entries));

  final Map<String, Future<void>> _locks = {};

  /// [work] alone among this client's escrow writes.
  Future<T> _locked<T>(String client, Future<T> Function() work) {
    final before = _locks[client] ?? Future<void>.value();
    final result = before.then((_) => work());
    _locks[client] = result.then((_) {}, onError: (_) {});
    return result;
  }

  String _realmOf(String client, Object? realm) {
    if (realm is! String ||
        !tenancy.realmsOf(client).any((r) => r.id == realm)) {
      throw const TomSecretsStoreError(
        404,
        'not_found',
        'no such realm of the client',
        reason: 'realm',
      );
    }
    return realm;
  }

  static String _hostOf(Object? host) {
    if (host is! String || !RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(host)) {
      throw const TomSecretsStoreError(
        400,
        'malformed',
        'a host name of letters, digits, ".", "_" and "-"',
        reason: 'host',
      );
    }
    return host;
  }

  // ── The client's admins ──────────────────────────────────────────────

  /// A client-admin request `confidential.*` of [device] / [keyId] in
  /// [client]: `confidential.set {realm, host, expectation}` (with the
  /// escrowed slot key), `confidential.get {realm, host}`,
  /// `confidential.remove {realm, host}`, `confidential.list`.
  Future<Map<String, Object?>> admin(
    String client,
    String device,
    String keyId,
    Map<String, Object?> body,
  ) async {
    final op = '${body['op']}';
    return _locked(client, () => _admin(client, device, keyId, op, body));
  }

  Future<Map<String, Object?>> _admin(
    String client,
    String device,
    String keyId,
    String op,
    Map<String, Object?> body,
  ) async {
    final entries = await _read(client);
    if (op == 'confidential.list') {
      return {
        'op': 'confidential.listed',
        'servers': [
          for (final MapEntry(:key, :value) in entries.entries)
            {
              'realm': key.split('/').first,
              'host': key.split('/').last,
              'confidential': TomSecretsConfidentialExpectation.fromJson(value)
                  ?.toPublicJson(),
            },
        ],
      };
    }
    final realm = _realmOf(client, body['realm']);
    final host = _hostOf(body['host']);
    final key = '$realm/$host';
    switch (op) {
      case 'confidential.get':
        final e = TomSecretsConfidentialExpectation.fromJson(entries[key]);
        return {
          'op': 'confidential.done',
          'realm': realm,
          'host': host,
          'confidential': ?e?.toPublicJson(),
        };
      case 'confidential.set':
        final e = TomSecretsConfidentialExpectation.fromJson(
          body['expectation'],
        );
        if (e == null || e.slotSecret?.length != 32) {
          throw const TomSecretsStoreError(
            400,
            'malformed',
            'an expectation with its escrowed slot key (32 bytes)',
            reason: 'expectation',
          );
        }
        entries[key] = e.toJson();
        await _write(client, entries);
        await record(client, realm, {
          'event': 'confidential_set',
          'host': host,
          'device': device,
          'keyId': keyId,
          'platform': e.platform.id,
          'current': ?e.current,
          'next': ?e.next,
        });
        return {
          'op': 'confidential.done',
          'realm': realm,
          'host': host,
          'confidential': e.toPublicJson(),
        };
      case 'confidential.remove':
        final removed = entries.remove(key) != null;
        await _write(client, entries);
        if (removed) {
          await record(client, realm, {
            'event': 'confidential_removed',
            'host': host,
            'device': device,
            'keyId': keyId,
          });
        }
        return {
          'op': 'confidential.done',
          'realm': realm,
          'host': host,
          'removed': removed,
        };
    }
    throw TomSecretsStoreError(
      400,
      'unsupported',
      'no client-admin request $op',
      details: {'op': op},
    );
  }

  // ── The confidential server ──────────────────────────────────────────

  /// `POST /v1/confidential/challenge`: a single-use nonce, bound with this
  /// server's fingerprint into the evidence of the release that follows.
  Map<String, Object?> challenge() {
    final now = _now;
    _challenges.removeWhere((_, until) => until.isBefore(now));
    if (_challenges.length >= maxChallenges) {
      throw const TomSecretsStoreError(
        429,
        'rate_limited',
        'too many open confidential challenges',
        reason: 'challenges',
      );
    }
    final nonce = base64Url
        .encode(List.generate(32, (_) => _random.nextInt(256)))
        .replaceAll('=', '');
    final until = now.add(challengeLifetime);
    _challenges[nonce] = until;
    return {
      'op': 'confidential.challenged',
      'server': serverId,
      'nonce': nonce,
      'expires': until.toIso8601String(),
    };
  }

  /// `POST /v1/confidential/release` from [address]: [body] `{client,
  /// realm, host, nonce, platform, evidence, certificates?, azure?,
  /// recipient, version}`. Answers `{sealed, state}`, the slot key sealed to
  /// the guest's one-time key, or refuses (`denied` with the reason).
  Future<Map<String, Object?>> release(
    Map<String, Object?> body, {
    required String address,
  }) async {
    final nonce = body['nonce'];
    final until = nonce is String ? _challenges.remove(nonce) : null;
    if (until == null || until.isBefore(_now)) {
      throw const TomSecretsStoreError(
        403,
        'denied',
        'no open challenge of this server: ask one first',
        reason: 'challenge',
      );
    }
    final client = body['client'];
    if (client is! String ||
        tenancy.clients[client]?.state != TomSecretsClientState.active) {
      throw const TomSecretsStoreError(
        404,
        'not_found',
        'no such active client',
        reason: 'client',
      );
    }
    final realm = _realmOf(client, body['realm']);
    final host = _hostOf(body['host']);
    final expectation = TomSecretsConfidentialExpectation.fromJson(
      (await _read(client))['$realm/$host'],
    );
    try {
      final checked = await tomSecretsCheckConfidentialRequest(
        body,
        handshakeHash: tomSecretsConfidentialServerBinding(
          server: serverId,
          nonce: base64Url.decode(base64Url.normalize(nonce! as String)),
        ),
        expectation: expectation,
        now: _now,
        kds: _kds,
        pcs: _pcs,
        trustedArks: config.amdArks ?? tomSecretsAmdArkFingerprints,
        trustedTdxRoots:
            config.tdxRoots ?? const {tomSecretsIntelSgxRootFingerprint},
      );
      final sealed = await tomSecretsAgeEncrypt(expectation!.slotSecret!, [
        checked.recipient,
      ]);
      await record(client, realm, {
        'event': 'confidential_release',
        'host': host,
        'platform': checked.report.platform.id,
        'state': checked.state,
        'version': '${body['version']}',
        'chip': ?checked.report.chip,
        'address': address,
        'collateral': checked.tcb.refs,
      });
      return {
        'op': 'confidential.released',
        'sealed': base64.encode(sealed),
        'state': checked.state,
      };
    } on TomSecretsConfidentialRefused catch (e) {
      await record(client, realm, {
        'event': 'confidential_refused:${e.reason}',
        'host': host,
        'platform': '${body['platform']}',
        'address': address,
        'message': e.message,
      });
      throw TomSecretsStoreError(403, 'denied', e.message, reason: e.reason);
    }
  }
}

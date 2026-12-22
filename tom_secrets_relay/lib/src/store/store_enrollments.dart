// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** Enrollment requests through the store server (protocol.md
/// 6.27): a workload machine posts its request to `POST /v1/enroll`
/// (`enroll.request {request, client, realm}`), the server keeps it for the
/// client's admins, who list it (`store.enrollments`) and answer it
/// (`store.enroll.answer`); the machine asks after it with
/// `POST /v1/enroll/status` (`enroll.status {id}`, answered `enroll.state
/// {id, state, groupKeys?}`).
///
/// The server checks only what it can without the realm's keys: the
/// request's own signatures (it proves the key it names), the client and
/// realm, the limits. Whether the machine may join is the approvers'
/// decision (its token, its group). A request is public keys and
/// signatures; it is kept in the sealed secret store, one record per
/// client (`enroll/<client>`) and an index from its id to its client
/// (`enroll-id/<id>`), so instances on one database share them.
library;

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;
import 'package:tom_secrets_age/tom_secrets_age.dart';

import 'secret_store.dart';
import 'store_service.dart' show TomSecretsStoreError;
import 'tenancy.dart';

/// The enrollment requests of a server's clients.
final class TomSecretsStoreEnrollments {
  /// The requests kept in [secrets] for the clients of [tenancy].
  TomSecretsStoreEnrollments({
    required this.secrets,
    required this.tenancy,
    required DateTime Function() clock,
  }) : _clock = clock;

  /// Where the requests are kept.
  final TomSecretsServerSecretStore secrets;

  /// The clients and realms.
  final TomSecretsTenancy tenancy;

  final DateTime Function() _clock;
  final Map<String, Future<void>> _locks = {};

  /// How long a request is kept.
  static const Duration lifetime = Duration(days: 7);

  /// The most requests a client keeps waiting.
  static const int maxWaiting = 32;

  /// The largest request (its JSON text).
  static const int maxBytes = 32 * 1024;

  DateTime get _now => _clock().toUtc();

  static String _recordHandle(String client) => 'enroll/$client';
  static String _idHandle(String id) => 'enroll-id/$id';

  static TomSecretsStoreError _malformed(String reason, String message) =>
      TomSecretsStoreError(400, 'malformed', message, reason: reason);

  static const TomSecretsStoreError _unknown = TomSecretsStoreError(
    404,
    'not_found',
    'no such enrollment request',
    reason: 'enrollment',
  );

  Future<T> _locked<T>(String client, Future<T> Function() body) {
    final before = _locks[client] ?? Future<void>.value();
    final result = before.then((_) => body());
    _locks[client] = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// The client's records by id, the expired ones dropped.
  Future<Map<String, Map<String, Object?>>> _read(String client) async {
    final text = await secrets.read(_recordHandle(client));
    if (text == null) return {};
    final all = (jsonDecode(text) as Map).cast<String, Object?>();
    final now = _now;
    return {
      for (final MapEntry(:key, :value) in all.entries)
        if (DateTime.parse('${(value! as Map)['expires']}').isAfter(now))
          key: (value as Map).cast<String, Object?>(),
    };
  }

  Future<void> _write(
    String client,
    Map<String, Map<String, Object?>> records,
  ) async {
    if (records.isEmpty) {
      await secrets.delete(_recordHandle(client));
    } else {
      await secrets.write(_recordHandle(client), jsonEncode(records));
    }
  }

  /// `enroll.request` from [address]: [body] `{request, client, realm}`.
  /// Answers `enroll.accepted {id, state}`; a request posted again answers
  /// its state. Throws [TomSecretsStoreError].
  Future<Map<String, Object?>> post(
    Map<String, Object?> body, {
    required String address,
  }) async {
    final request = body['request'];
    final clientId = body['client'];
    final realmId = body['realm'];
    if (request is! Map) throw _malformed('request', 'no enrollment request');
    if (clientId is! String || realmId is! String) {
      throw _malformed('client', 'an enrollment names its client and realm');
    }
    final json = request.cast<String, Object?>();
    if (utf8.encode(jsonEncode(json)).length > maxBytes) {
      throw _malformed('request', 'the request is larger than 32 KiB');
    }
    if (json['format'] != 'tsm-enrollment-request' ||
        json['version'] != 1 ||
        json['group'] is! String ||
        json['device'] is! String ||
        json['approverKey'] is! Map) {
      throw _malformed('request', 'not tsm-enrollment-request version 1');
    }
    final TomSecretsApproverPublicKey key;
    try {
      key = TomSecretsApproverPublicKey.fromJson(
        (json['approverKey']! as Map).cast<String, Object?>(),
      );
    } on Object {
      throw _malformed('request', 'its approver key cannot be read');
    }
    final signedBy = await tomSecretsWorkloadSignedBy(
      TomSecretsWorkloadLabels.enrollRequest,
      json,
      [key],
    );
    if (signedBy == null) {
      throw const TomSecretsStoreError(
        403,
        'denied',
        'the request is not signed with the key it names',
        reason: 'signature',
      );
    }
    await tenancy.refresh();
    final client = tenancy.clients[clientId];
    if (client == null ||
        client.state != TomSecretsClientState.active ||
        tenancy.realm(clientId, realmId) == null) {
      throw const TomSecretsStoreError(
        404,
        'not_found',
        'no such realm',
        reason: 'realm',
      );
    }
    final id = sha256
        .convert(
          tomSecretsWorkloadSignedBytes(
            TomSecretsWorkloadLabels.enrollRequest,
            json,
          ),
        )
        .toString()
        .substring(0, 32);
    return _locked(clientId, () async {
      final records = await _read(clientId);
      final known = records[id];
      if (known != null) {
        return {'op': 'enroll.accepted', 'id': id, 'state': known['state']};
      }
      final waiting = records.values.where((r) => r['state'] == 'waiting');
      if (waiting.length >= maxWaiting) {
        throw const TomSecretsStoreError(
          429,
          'rate_limited',
          'too many enrollment requests wait for this client',
          reason: 'enrollments',
        );
      }
      final now = _now;
      records[id] = {
        'id': id,
        'realm': realmId,
        'request': json,
        'state': 'waiting',
        'received': now.toIso8601String(),
        'expires': now.add(lifetime).toIso8601String(),
        'address': address,
      };
      await _write(clientId, records);
      await secrets.write(_idHandle(id), clientId);
      return {'op': 'enroll.accepted', 'id': id, 'state': 'waiting'};
    });
  }

  /// `enroll.status {id}`: answers `enroll.state {id, state, groupKeys?}`;
  /// a request kept no longer is `expired`, one never posted unknown.
  Future<Map<String, Object?>> status(Map<String, Object?> body) async {
    final id = body['id'];
    if (id is! String || !RegExp(r'^[0-9a-f]{32}$').hasMatch(id)) {
      throw _malformed('id', 'an enrollment request id');
    }
    final client = await secrets.read(_idHandle(id));
    if (client == null) throw _unknown;
    final record = (await _read(client))[id];
    if (record == null) {
      await secrets.delete(_idHandle(id));
      return {'op': 'enroll.state', 'id': id, 'state': 'expired'};
    }
    return {
      'op': 'enroll.state',
      'id': id,
      'state': record['state'],
      'groupKeys': ?record['groupKeys'],
    };
  }

  /// `store.enrollments` for a client admin of [client]: the requests
  /// waiting (`store.enrollmentList {requests: [{id, realm, request,
  /// received}]}`).
  Future<Map<String, Object?>> list(String client) async {
    final records = await _read(client);
    return {
      'op': 'store.enrollmentList',
      'requests': [
        for (final r in records.values)
          if (r['state'] == 'waiting')
            {
              'id': r['id'],
              'realm': r['realm'],
              'request': r['request'],
              'received': r['received'],
            },
      ],
    };
  }

  /// `store.enroll.answer {id, decision, groupKeys?}` of a client admin of
  /// [client]: the request approved (its group key file's locator kept for
  /// the machine) or refused.
  Future<Map<String, Object?>> answer(
    String client,
    Map<String, Object?> body,
  ) async {
    final id = body['id'];
    final decision = body['decision'];
    final groupKeys = body['groupKeys'];
    if (id is! String) throw _malformed('id', 'an enrollment request id');
    if (decision != 'approve' && decision != 'refuse') {
      throw _malformed('decision', 'approve or refuse');
    }
    if (decision == 'approve' && groupKeys is! String) {
      throw _malformed('groupKeys', 'an approval names the group key file');
    }
    return _locked(client, () async {
      final records = await _read(client);
      final record = records[id];
      if (record == null) throw _unknown;
      record['state'] = decision == 'approve' ? 'approved' : 'refused';
      if (decision == 'approve') record['groupKeys'] = groupKeys;
      await _write(client, records);
      return {
        'op': 'store.enroll.answered',
        'id': id,
        'state': record['state'],
      };
    });
  }
}

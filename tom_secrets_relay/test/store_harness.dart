// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A store over loopback for the store tests: owner requests signed with
/// the server's owner key, client-admin requests, device lists, sessions,
/// writes and fetches. Demo data only.
library;

import 'dart:convert';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:tom_secrets_age/tom_secrets_age.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';

/// A device: its name and approver key.
final class StoreDevice {
  StoreDevice(this.name, this.key);
  final String name;
  final TomSecretsApproverKey key;

  static Future<StoreDevice> make(String name, int seed) async => StoreDevice(
    name,
    await TomSecretsApproverKey.fromSeeds(
      List.filled(32, seed),
      List.filled(32, seed + 100),
    ),
  );

  Map<String, Object?> entry(String access, {String role = 'device'}) => {
    'device': name,
    'role': role,
    'access': access,
    'approverKey': key.publicKey.toJson(),
    'approverKeyId': key.keyId,
  };
}

/// A time as the store's objects write it.
String storeTime() =>
    DateTime.now().toUtc().toIso8601String().replaceFirst(RegExp(r'\.\d+'), '');

String _nonce() {
  final r = Random.secure();
  return base64.encode([for (var i = 0; i < 16; i++) r.nextInt(256)]);
}

/// The store of a running [relay].
final class StoreHarness {
  StoreHarness._(this.relay, this.server, this.owner);

  /// Connects to [relay]'s store.
  static Future<StoreHarness> of(RelayHarness relay, {String? keys}) async {
    final server =
        ((RelayHarness.json((await relay.send('GET', '/v1/identity')).body)!
                as Map)['fingerprint'])!
            as String;
    final owner = (await TomSecretsServerKeys.loadOwner(
      keys ?? p.join(relay.storage.path, 'store', 'keys'),
    ))!;
    return StoreHarness._(relay, server, owner);
  }

  final RelayHarness relay;

  /// The server's identity fingerprint.
  final String server;

  /// The owner key.
  final TomSecretsCompositeKey owner;

  /// A JSON POST, answered with its status and JSON.
  Future<({int status, Map<String, Object?> json})> post(
    String path,
    Object body, {
    String? session,
  }) async {
    final r = await relay.send(
      'POST',
      path,
      body: utf8.encode(jsonEncode(body)),
      headers: {'authorization': ?(session == null ? null : 'Tsm $session')},
    );
    return (
      status: r.status,
      json: (RelayHarness.json(r.body)! as Map).cast<String, Object?>(),
    );
  }

  /// A signed owner request.
  Future<Map<String, Object?>> ownerRequest(
    Map<String, Object?> request,
  ) async => (await post(
    '/v1/owner',
    await TomSecretsStoreService.signOwnerRequest(owner, server, request),
  )).json;

  /// A client-admin request of [admin] in [client].
  Future<Map<String, Object?>> adminRequest(
    StoreDevice admin,
    String client,
    Map<String, Object?> body,
  ) async {
    final signed = await tomSecretsSignStoreObject(
      admin.key,
      TomSecretsStoreLabels.request,
      {
        'server': server,
        'client': client,
        'device': admin.name,
        'keyId': admin.key.keyId,
        'body': jsonEncode({'client': client, ...body}),
        'nonce': _nonce(),
        'time': storeTime(),
      },
    );
    return (await post(
      '/v1/store/ops',
      {'op': 'store.signed', ...signed}..remove('server'),
    )).json;
  }

  /// [vault]'s device list signed by [admin].
  Future<Map<String, Object?>> deviceList(
    StoreDevice admin,
    String client,
    String realm,
    String vault,
    List<Map<String, Object?>> devices, {
    int version = 1,
  }) => tomSecretsSignStoreObject(admin.key, TomSecretsStoreLabels.devices, {
    'server': server,
    'client': client,
    'realm': realm,
    'vault': vault,
    'version': '$version',
    'devices': devices,
    'admin': admin.name,
    'issued': storeTime(),
  });

  /// A session of [device] in [client]/[realm].
  Future<String> session(
    StoreDevice device,
    String client,
    String realm,
  ) async {
    final c = await relay.send(
      'GET',
      '/v1/store/challenge?clientNonce=${base64Url.encode(List.filled(32, 7))}',
    );
    final challenge = (RelayHarness.json(c.body)! as Map)
        .cast<String, Object?>();
    final signed = await tomSecretsSignStoreObject(
      device.key,
      TomSecretsStoreLabels.auth,
      {
        'client': client,
        'realm': realm,
        'device': device.name,
        'keyId': device.key.keyId,
        'nonce': challenge['nonce'],
        'clientNonce': challenge['clientNonce'],
        'time': storeTime(),
        'server': server,
      },
    );
    return (await post(
          '/v1/store/session',
          {'op': 'store.auth', ...signed}..remove('server'),
        )).json['token']!
        as String;
  }

  /// A store operation in session [s].
  Future<Map<String, Object?>> op(String s, Map<String, Object?> body) async =>
      (await post('/v1/store/ops', body, session: s)).json;

  /// [bytes] uploaded and written as [vault] at [version] over
  /// [previousBlob]; answers the write's answer and its record.
  Future<({Map<String, Object?> answer, Map<String, Object?> record})> write(
    StoreDevice device,
    String s,
    String client,
    String realm,
    String vault,
    int version,
    List<int> bytes, {
    String previousBlob = '',
  }) async {
    final blob = tomSecretsBlobId(bytes);
    await relay.send(
      'PUT',
      '/v1/store/blobs/$client/$realm/$blob',
      body: bytes,
      headers: {'authorization': 'Tsm $s'},
    );
    final record = await tomSecretsSignStoreObject(
      device.key,
      TomSecretsStoreLabels.write,
      {
        'server': server,
        'client': client,
        'realm': realm,
        'vault': vault,
        'version': '$version',
        'previousBlob': previousBlob,
        'blob': blob,
        'size': bytes.length,
        'writer': device.name,
        'written': storeTime(),
      },
    );
    final answer = await op(
      s,
      {'op': 'store.write', ...record}..remove('server'),
    );
    return (answer: answer, record: record);
  }

  /// [device]'s signed head of [vault] at [version] with [blob].
  Future<Map<String, Object?>> signedHead(
    StoreDevice device,
    String client,
    String realm,
    String vault,
    int version,
    String blob,
  ) => tomSecretsSignStoreObject(device.key, TomSecretsStoreLabels.head, {
    'server': server,
    'client': client,
    'realm': realm,
    'vault': vault,
    'version': '$version',
    'blob': blob,
    'device': device.name,
    'time': storeTime(),
  });
}

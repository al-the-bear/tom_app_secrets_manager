// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The tenant key service (protocol.md 6.33): a principal proving
/// an OIDC identity of an issuer the tenant trusts wraps and unwraps with
/// its granted key, reads its version and status, rotates when granted;
/// older versions stay unwrappable; a disabled, deleted or pending key is
/// refused with its own kind; grants allow only what they name and their
/// revocation holds at once; an import through the vault's RSA import key
/// starts pending, is confirmed or discarded, and an unconfirmed one is gone
/// after an hour; every use lands in the realm's audit with its request id.
/// Demo data only.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' show RSAPublicKey;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart'
    show TomLogLevel, TomLogOutput, tomLog;
import 'package:tom_crypto/tom_crypto.dart' show TomRsaAesKeyWrap;
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'key_service_support.dart';
import 'relay_harness.dart';
import 'store_harness.dart';

const _relay = TomSecretsRelayConfig(
  mode: TomSecretsRelayMode.open,
  requestsPerSecond: 1000,
  requestsPerMinute: 100000,
  requestsPerDay: 1000000,
);

const _key = 'main/uam/tenant-key';

/// A [TomLogOutput] keeping every message, so a test sees what was logged.
final class _CapturingLogOutput extends TomLogOutput {
  final List<String> messages = [];
  @override
  void output(
    TomLogLevel loggerLevel,
    TomLogLevel logLevel,
    String level,
    Object message,
    String isolateName,
    DateTime timeStamp, [
    String? origin,
  ]) => messages.add('$level ${convertToString(message)}');
}

BigInt _big(Object? text) {
  var v = BigInt.zero;
  for (final b in base64Url.decode(base64Url.normalize('$text'))) {
    v = (v << 8) | BigInt.from(b);
  }
  return v;
}

void main() {
  late RelayHarness relay;
  late StoreHarness store;
  late StoreDevice admin;
  late DemoIssuer issuer;
  var now = DateTime.now().toUtc();

  setUp(() async {
    now = DateTime.now().toUtc();
    issuer = await DemoIssuer.start();
    relay = await RelayHarness.start(_relay, clock: () => now);
    store = await StoreHarness.of(relay);
    admin = await StoreDevice.make('mbp', 1);
    await store.ownerRequest({
      'op': 'owner.client.create',
      'client': 'acme',
      'name': 'Acme Demo',
      'policy': {
        'maxRealms': 2,
        'storageKinds': ['local'],
      },
      'admin': {
        'device': admin.name,
        'approverKey': admin.key.publicKey.toJson(),
      },
    });
    await store.adminRequest(admin, 'acme', {
      'op': 'store.realm.create',
      'realm': 'main',
      'storage': 'local',
      'devices': await store.deviceList(admin, 'acme', 'main', 'p.kdbx', [
        admin.entry('write', role: 'approver'),
      ]),
    });
    expect(
      (await store.adminRequest(admin, 'acme', {
        'op': 'key.trust.set',
        'trust': {
          'id': 'uam',
          'kind': 'oidc',
          'issuer': issuer.url,
          'subject': 'tom-uam',
          'audience': 'tsm-key-service',
        },
      }))['op'],
      'key.done',
    );
  });

  tearDown(() async {
    await relay.stop();
    await issuer.close();
  });

  Future<Map<String, Object?>> tenant(Map<String, Object?> body) =>
      store.adminRequest(admin, 'acme', body);

  Future<void> grant(List<String> ops, {String key = _key}) async {
    final a = await tenant({
      'op': 'key.grant.set',
      'key': key,
      'principal': 'uam',
      'ops': ops,
    });
    expect(a['op'], 'key.done', reason: '$a');
  }

  /// A key service request as the principal, with [token] (default: a good
  /// one) and [requestId].
  Future<({int status, Map<String, Object?> json})> call(
    String op, {
    String key = _key,
    Map<String, Object?> fields = const {},
    String? token,
    String? requestId,
    bool noCredential = false,
  }) async {
    final r = await relay.send(
      'POST',
      '/v1/keys',
      body: utf8.encode(
        jsonEncode({'op': op, 'client': 'acme', 'key': key, ...fields}),
      ),
      headers: {
        if (!noCredential) 'authorization': 'Bearer ${token ?? issuer.token()}',
        'x-request-id': ?requestId,
      },
    );
    return (
      status: r.status,
      json: (RelayHarness.json(r.body)! as Map).cast<String, Object?>(),
    );
  }

  Matcher refused(String kind) =>
      isA<({int status, Map<String, Object?> json})>().having(
        (r) => r.json['kind'],
        'kind',
        kind,
      );

  test('the principal\'s OIDC token is the key service\'s own: the server '
      'neither reads nor warns about it (TomEndpointCredentials)', () async {
    expect((await tenant({'op': 'key.create', 'key': _key}))['op'], 'key.done');
    await grant(['encrypt', 'decrypt']);
    final installed = tomLog.logOutput;
    final captured = _CapturingLogOutput();
    tomLog.logOutput = captured;
    try {
      final wrapped = await call(
        'key.wrap',
        fields: {'plaintext': base64.encode(List.filled(32, 7))},
      );
      expect(wrapped.status, 200, reason: '${wrapped.json}');
      // A token of the trusted issuer that does not verify reaches the
      // key service's own check (refused there), unread by the server.
      final forged = await call(
        'key.wrap',
        fields: {'plaintext': base64.encode(List.filled(32, 7))},
        token: '${issuer.token()}x',
      );
      expect(forged.status, isNot(200));
    } finally {
      tomLog.logOutput = installed;
    }
    final bearer = captured.messages.where(
      (m) => m.contains('Rejected') && m.contains('bearer'),
    );
    expect(bearer, isEmpty, reason: captured.messages.join('\n'));
  });

  test('wrap and unwrap with the current version; a rotation keeps the '
      'older one unwrappable and shows in version; status', () async {
    expect((await tenant({'op': 'key.create', 'key': _key}))['op'], 'key.done');
    await grant(['decrypt', 'encrypt', 'read', 'rotate']);
    final dataKey = List<int>.generate(32, (i) => i);
    final w1 = await call(
      'key.wrap',
      fields: {'plaintext': base64.encode(dataKey)},
    );
    expect(w1.status, 200, reason: '${w1.json}');
    expect(w1.json['version'], 1);
    final again = await call(
      'key.wrap',
      fields: {'plaintext': base64.encode(dataKey)},
    );
    expect(again.json['ciphertext'], isNot(w1.json['ciphertext']));
    final rotated = await call('key.rotate');
    expect(rotated.json['version'], 2);
    final version = await call('key.version');
    expect(version.json['current'], 2);
    expect(
      (version.json['versions']! as List).map((v) => (v as Map)['version']),
      [1, 2],
    );
    final u1 = await call(
      'key.unwrap',
      fields: {'ciphertext': w1.json['ciphertext']},
    );
    expect(base64.decode('${u1.json['plaintext']}'), dataKey);
    expect(u1.json['version'], 1);
    final w2 = await call(
      'key.wrap',
      fields: {'plaintext': base64.encode(dataKey)},
    );
    expect(w2.json['version'], 2);
    expect((await call('key.status')).json['state'], 'enabled');
    // The tenant's own rotation shows in version too.
    await tenant({'op': 'key.rotate', 'key': _key});
    expect((await call('key.version')).json['current'], 3);
  });

  test('disabled, enabled, deleted (confirmed by the tenant): refused with '
      'their own kinds', () async {
    await tenant({'op': 'key.create', 'key': _key});
    await grant(['encrypt', 'decrypt', 'read']);
    final w = await call(
      'key.wrap',
      fields: {
        'plaintext': base64.encode([1, 2, 3]),
      },
    );
    await tenant({'op': 'key.disable', 'key': _key});
    expect((await call('key.status')).json['state'], 'disabled');
    final d = await call(
      'key.unwrap',
      fields: {'ciphertext': w.json['ciphertext']},
    );
    expect(d, refused('key_disabled'));
    expect(d.status, 403);
    await tenant({'op': 'key.enable', 'key': _key});
    expect(
      (await call(
        'key.unwrap',
        fields: {'ciphertext': w.json['ciphertext']},
      )).status,
      200,
    );
    // Deletion needs the path named again.
    expect(
      (await tenant({'op': 'key.delete', 'key': _key}))['kind'],
      'invalid_input',
    );
    await tenant({'op': 'key.delete', 'key': _key, 'confirm': _key});
    // The tombstone stays, and its grants with it: the caller is told.
    expect((await call('key.status')).json['state'], 'deleted');
    expect(
      await call('key.unwrap', fields: {'ciphertext': w.json['ciphertext']}),
      refused('key_deleted'),
    );
    expect(
      (await tenant({'op': 'key.enable', 'key': _key}))['kind'],
      'invalid_input',
    );
  });

  test(
    'grants: only what they name; a revocation holds at once; no '
    'identity, another subject or audience, or another client refused',
    () async {
      await tenant({'op': 'key.create', 'key': _key});
      expect(await call('key.status'), refused('not_authorized'));
      await grant(['read']);
      expect((await call('key.status')).status, 200);
      expect(
        await call(
          'key.wrap',
          fields: {
            'plaintext': base64.encode([1]),
          },
        ),
        refused('not_authorized'),
      );
      expect(await call('key.rotate'), refused('not_authorized'));
      // A grant names only the operations a principal may have.
      for (final bad in ['delete', 'export', 'list']) {
        expect(
          (await tenant({
            'op': 'key.grant.set',
            'key': _key,
            'principal': 'uam',
            'ops': [bad],
          }))['kind'],
          'invalid_input',
        );
      }
      expect(
        await call('key.status', noCredential: true),
        refused('not_authorized'),
      );
      expect(
        await call('key.status', token: issuer.token(subject: 'other')),
        refused('not_authorized'),
      );
      expect(
        await call('key.status', token: issuer.token(audience: 'other')),
        refused('not_authorized'),
      );
      expect(
        await call('key.status', token: '${issuer.token()}x'),
        refused('not_authorized'),
      );
      await tenant({'op': 'key.grant.revoke', 'key': _key, 'principal': 'uam'});
      expect(await call('key.status'), refused('not_authorized'));
      // An unknown key, or a malformed path.
      await grant(['read'], key: 'main/uam/other');
      expect(
        await call('key.status', key: 'main/uam/other'),
        refused('not_found'),
      );
      expect(
        await call('key.status', key: 'main//x'),
        refused('invalid_input'),
      );
    },
  );

  test('wrapped import: the vault\'s import key, pending until confirmed, '
      'discarded by its importer or after an hour', () async {
    await grant(['import', 'encrypt', 'decrypt', 'read'], key: _key);
    final ik = await call('key.importKey', key: 'main/uam');
    expect(ik.status, 200, reason: '${ik.json}');
    final jwk = (ik.json['jwk']! as Map).cast<String, Object?>();
    expect(ik.json['algorithm'], 'CKM_RSA_AES_KEY_WRAP');
    final public = RSAPublicKey(_big(jwk['n']), _big(jwk['e']));
    expect(public.modulus!.bitLength, greaterThanOrEqualTo(3072));
    final material = Uint8List.fromList(
      List.generate(32, (_) => Random.secure().nextInt(256)),
    );
    final wrapped = TomRsaAesKeyWrap.wrap(public, material);
    final imported = await call(
      'key.import',
      key: 'main/uam',
      fields: {'kid': ik.json['kid'], 'wrapped': base64.encode(wrapped)},
    );
    expect(imported.json['state'], 'pending', reason: '${imported.json}');
    expect(imported.json['key'], _key);
    expect((await call('key.status')).json['state'], 'pending');
    expect(
      await call(
        'key.wrap',
        fields: {
          'plaintext': base64.encode([1]),
        },
      ),
      refused('key_pending'),
    );
    expect((await call('key.confirm')).json['state'], 'enabled');
    final w = await call(
      'key.wrap',
      fields: {
        'plaintext': base64.encode([9, 9]),
      },
    );
    expect(
      base64.decode(
        '${(await call('key.unwrap', fields: {'ciphertext': w.json['ciphertext']})).json['plaintext']}',
      ),
      [9, 9],
    );
    // Not 32 bytes of key material, or wrapped for another key: refused.
    await grant(['import', 'read'], key: 'main/uam/second');
    expect(
      await call(
        'key.import',
        key: 'main/uam/second',
        fields: {
          'kid': ik.json['kid'],
          'wrapped': base64.encode(TomRsaAesKeyWrap.wrap(public, [1, 2, 3])),
        },
      ),
      refused('invalid_input'),
    );
    // A second import discarded by its importer.
    await call(
      'key.import',
      key: 'main/uam/second',
      fields: {
        'kid': ik.json['kid'],
        'wrapped': base64.encode(TomRsaAesKeyWrap.wrap(public, material)),
      },
    );
    expect(
      (await call('key.discard', key: 'main/uam/second')).json['discarded'],
      isTrue,
    );
    expect(
      await call('key.status', key: 'main/uam/second'),
      refused('not_found'),
    );
    // A third, left alone, is gone after the hour.
    await call(
      'key.import',
      key: 'main/uam/second',
      fields: {
        'kid': ik.json['kid'],
        'wrapped': base64.encode(TomRsaAesKeyWrap.wrap(public, material)),
      },
    );
    now = now.add(const Duration(minutes: 61));
    final later = issuer.token(life: const Duration(hours: 2));
    expect(
      await call('key.status', key: 'main/uam/second', token: later),
      refused('not_found'),
    );
    // A confirmed key is never discarded by the principal.
    expect(await call('key.discard', token: later), refused('invalid_input'));
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('every use and refusal in the realm\'s audit with its request id, '
      'no key material; the tenant lists keys, grants and trusts', () async {
    await tenant({'op': 'key.create', 'key': _key});
    await grant(['encrypt', 'read']);
    final secret = base64.encode(List.filled(32, 0x5a));
    await call(
      'key.wrap',
      fields: {'plaintext': secret},
      requestId: 'uam-req-1',
    );
    await call(
      'key.unwrap',
      fields: {'ciphertext': 'AAAA'},
      requestId: 'uam-req-2',
    );
    final s = await store.session(admin, 'acme', 'main');
    final records =
        ((await store.op(s, {
                  'op': 'store.audit',
                  'client': 'acme',
                  'realm': 'main',
                }))['records']!
                as List)
            .cast<Map>();
    final wrap = records.firstWhere((r) => r['requestId'] == 'uam-req-1');
    expect(wrap['event'], 'key_wrap');
    expect(wrap['principal'], 'uam');
    expect(wrap['key'], _key);
    final refusal = records.firstWhere((r) => r['requestId'] == 'uam-req-2');
    expect(refusal['event'], 'key_refused');
    expect(refusal['kind'], 'not_authorized');
    expect(jsonEncode(records), isNot(contains(secret)));
    expect(
      records.map((r) => r['event']),
      containsAll([
        'key_admin_create',
        'key_admin_grant_set',
        'key_admin_trust_set',
      ]),
    );
    final list = await tenant({'op': 'key.list'});
    final key = ((list['keys']! as List).single as Map);
    expect(key['key'], _key);
    expect((key['grants']! as Map)['uam'], ['encrypt', 'read']);
    expect(((list['trusts']! as List).single as Map)['issuer'], issuer.url);
    expect(jsonEncode(list), isNot(contains('material')));
  });
}

// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** A realm's head log on the server (protocol.md 6.21): every write
/// record and every device-signed head handed over appended once, the tree
/// head signed with the identity key and answered with every head, the
/// consistency and audit paths verifying, foreign or unsigned heads
/// refused, the log kept across a restart. Demo data only.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_secrets_age/tom_secrets_age.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';
import 'store_harness.dart';

const _relay = TomSecretsRelayConfig(
  mode: TomSecretsRelayMode.open,
  requestsPerSecond: 1000,
  requestsPerMinute: 100000,
  requestsPerDay: 1000000,
);

void main() {
  late RelayHarness relay;
  late StoreHarness store;
  late StoreDevice admin, phone, stranger;
  late Uint8List identity;

  Future<void> started({RelayHarness? again}) async {
    relay = again ?? await RelayHarness.start(_relay);
    store = await StoreHarness.of(relay);
    identity = base64.decode(
      (RelayHarness.json((await relay.send('GET', '/v1/identity')).body)!
              as Map)['identity']!
          as String,
    );
  }

  setUp(() async {
    await started();
    admin = await StoreDevice.make('mbp', 1);
    phone = await StoreDevice.make('phone', 2);
    stranger = await StoreDevice.make('stranger', 3);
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
        phone.entry('read'),
      ]),
    });
  });
  tearDown(() => relay.stop());

  List<Uint8List> hexes(Object? list) => [
    for (final h in (list as List? ?? const [])) tomSecretsHexBytes('$h'),
  ];

  test('every write record is logged; the tree head is signed and the '
      'proofs verify against it', () async {
    final s = await store.session(admin, 'acme', 'main');
    var answer = await store.op(s, {
      'op': 'store.head',
      'client': 'acme',
      'realm': 'main',
    });
    final empty = (answer['sth']! as Map).cast<String, Object?>();
    expect(empty['size'], 0);
    expect(await tomSecretsTreeHeadSignedBy(empty, identity), isTrue);

    final w1 = await store.write(admin, s, 'acme', 'main', 'p.kdbx', 1, [1]);
    final w2 = await store.write(admin, s, 'acme', 'main', 'p.kdbx', 2, [
      2,
    ], previousBlob: tomSecretsBlobId([1]));
    expect(w2.answer['op'], 'store.written');
    answer = await store.op(s, {
      'op': 'store.head',
      'client': 'acme',
      'realm': 'main',
    });
    final sth = (answer['sth']! as Map).cast<String, Object?>();
    expect(sth['size'], 2);
    expect(
      await tomSecretsTreeHeadSignedBy(
        sth,
        identity,
        client: 'acme',
        realm: 'main',
      ),
      isTrue,
    );
    final leaves = [
      for (final w in [w1, w2]) tomSecretsHeadLeaf(w.record),
    ];
    final proof = await store.op(s, {
      'op': 'store.log.proof',
      'client': 'acme',
      'realm': 'main',
      'from': 1,
      'to': 2,
      'leaves': leaves,
    });
    expect(proof['op'], 'store.log', reason: '$proof');
    // The tree of one leaf is the first write's leaf itself.
    expect(
      tomSecretsVerifyConsistency(
        1,
        2,
        tomSecretsHexBytes(leaves.first),
        tomSecretsHexBytes('${sth['root']}'),
        hexes(proof['consistency']),
      ),
      isTrue,
    );
    for (final i in (proof['inclusion']! as List).cast<Map>()) {
      expect(
        tomSecretsVerifyInclusion(
          tomSecretsHexBytes('${i['leaf']}'),
          i['index']! as int,
          2,
          hexes(i['path']),
          tomSecretsHexBytes('${sth['root']}'),
        ),
        isTrue,
      );
    }
    expect((proof['inclusion']! as List).length, 2);
  });

  test('signed heads handed over are logged once; a stranger\'s or another '
      'realm\'s head is refused; the log survives a restart', () async {
    final s = await store.session(admin, 'acme', 'main');
    await store.write(admin, s, 'acme', 'main', 'p.kdbx', 1, [1]);
    final p = await store.session(phone, 'acme', 'main');
    final head = await store.signedHead(
      phone,
      'acme',
      'main',
      'p.kdbx',
      1,
      tomSecretsBlobId([1]),
    );
    var put = await store.op(p, {
      'op': 'store.heads.put',
      'client': 'acme',
      'realm': 'main',
      'heads': [head],
    });
    expect(put['op'], 'store.log', reason: '$put');
    expect((put['sth']! as Map)['size'], 2);
    final inclusion = (put['inclusion']! as List).cast<Map>().single;
    expect(inclusion['leaf'], tomSecretsHeadLeaf(head));
    put = await store.op(p, {
      'op': 'store.heads.put',
      'client': 'acme',
      'realm': 'main',
      'heads': [head],
    });
    expect((put['sth']! as Map)['size'], 2, reason: 'logged once');

    final foreign = await store.signedHead(
      stranger,
      'acme',
      'main',
      'p.kdbx',
      1,
      tomSecretsBlobId([9]),
    );
    put = await store.op(p, {
      'op': 'store.heads.put',
      'client': 'acme',
      'realm': 'main',
      'heads': [foreign],
    });
    expect((put['details']! as Map)['reason'], 'bad_signature');
    final elsewhere = await store.signedHead(
      phone,
      'acme',
      'other',
      'p.kdbx',
      1,
      tomSecretsBlobId([1]),
    );
    put = await store.op(p, {
      'op': 'store.heads.put',
      'client': 'acme',
      'realm': 'main',
      'heads': [elsewhere],
    });
    expect((put['details']! as Map)['reason'], 'heads');

    final before =
        (await store.op(p, {
              'op': 'store.head',
              'client': 'acme',
              'realm': 'main',
            }))['sth']!
            as Map;
    final storage = relay.storage;
    await relay.stop(keepStorage: true);
    await started(again: await RelayHarness.start(_relay, storage: storage));
    final after = await store.op(await store.session(admin, 'acme', 'main'), {
      'op': 'store.head',
      'client': 'acme',
      'realm': 'main',
    });
    expect((after['sth']! as Map)['size'], 2);
    expect((after['sth']! as Map)['root'], before['root']);
  });
}

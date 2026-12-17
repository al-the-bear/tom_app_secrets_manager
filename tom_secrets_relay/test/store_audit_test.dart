// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The store's audit on tom_core's audit trail: the owner's changes
/// (refused ones too) with their signers, every head-log append with the
/// tree head it signs, every blob fetched, asked by the owner through
/// `owner.audit`; the hash chain verifies, anchors are signed with the
/// identity key, an older `audit.jsonl` is taken in. Demo data only.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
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
  late StoreDevice admin;

  setUp(() async {
    relay = await RelayHarness.start(_relay);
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
  });
  tearDown(() => relay.stop());

  Future<List<Map<String, Object?>>> asked(Map<String, Object?> filter) async {
    final answer = await store.ownerRequest({'op': 'owner.audit', ...filter});
    expect(answer['op'], 'owner.auditList', reason: '$answer');
    return [
      for (final r in answer['records']! as List)
        (r as Map).cast<String, Object?>(),
    ];
  }

  test('the owner\'s changes are recorded with their signers, refused ones '
      'too, reads not', () async {
    await store.ownerRequest({'op': 'owner.clients'});
    final refused = await store.ownerRequest({
      'op': 'owner.client.suspend',
      'client': 'nobody',
      'suspended': true,
    });
    expect(refused['op'], 'error');
    final records = await asked({'target': TomSecretsAuditTargets.owner});
    expect(records.map((r) => r['event']), [
      'owner.client.suspend',
      'owner.client.create',
    ]);
    final create = records.last;
    expect(create['outcome'], 'succeeded');
    expect(create['client'], 'acme');
    expect(create['actor'], store.owner.fingerprint);
    expect(create['signers'], [store.owner.fingerprint]);
    expect(records.first['outcome'], 'failed');
    // Asked by client.
    expect(
      (await asked({
        'target': TomSecretsAuditTargets.owner,
        'client': 'acme',
      })).map((r) => r['event']),
      ['owner.client.create'],
    );
  });

  test('a write is recorded with the tree head the head log signs; a fetch '
      'is recorded', () async {
    final s = await store.session(admin, 'acme', 'main');
    final bytes = utf8.encode('demo vault v1');
    final w = await store.write(admin, s, 'acme', 'main', 'p.kdbx', 1, bytes);
    expect(w.answer['op'], 'store.written', reason: '${w.answer}');
    final blob = w.answer['blob']! as String;
    final fetched = await relay.send(
      'GET',
      '/v1/store/blobs/acme/main/$blob',
      headers: {'authorization': 'Tsm $s'},
    );
    expect(fetched.status, 200);

    final log = await asked({'target': TomSecretsAuditTargets.headLog});
    expect(log, hasLength(1));
    expect(log.single['event'], 'write');
    expect(log.single['key'], 'acme/main');
    expect(log.single['vault'], 'p.kdbx');
    expect(log.single['actor'], 'mbp/${admin.key.keyId}');
    final sth = (log.single['sth']! as Map).cast<String, Object?>();
    final heads = await store.op(s, {
      'op': 'store.head',
      'client': 'acme',
      'realm': 'main',
    });
    // The tree head recorded is the one the store answers.
    expect(sth, (heads['sth']! as Map).cast<String, Object?>());

    final fetches = await asked({'target': TomSecretsAuditTargets.blob});
    expect(fetches.single['key'], 'acme/main/$blob');
    expect(fetches.single['size'], bytes.length);
  });

  test('the chain verifies and its anchors are signed with the identity '
      'key', () async {
    final audit = relay.app.state.store!.audit;
    expect(await audit.verify(), isTrue);
    final anchor = await audit.anchors.publishNow();
    final identity = relay.app.state.store!.keys.identity;
    final verifier = TomSecretsAuditAnchorVerifier(
      identity.fingerprint,
      identity.publicKey,
    );
    expect(await verifier.verify(anchor), isTrue);
    expect(
      Directory(
        p.join(relay.storage.path, 'store', 'audit-anchors'),
      ).listSync(),
      isNotEmpty,
    );
    final other = TomSecretsAuditAnchorVerifier(
      store.owner.fingerprint,
      store.owner.publicKey,
    );
    expect(await other.verify(anchor), isFalse);
  });

  test('an older server\'s audit.jsonl is taken in at the start', () async {
    await relay.stop();
    final dir = await Directory.systemTemp.createTemp('relay_audit');
    final file = File(p.join(dir.path, 'store', 'audit.jsonl'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        '${jsonEncode({'at': '2026-11-30T10:00:00.000Z', 'event': 'invitation_used', 'invitation': 'inv1', 'client': 'acme'})}\n',
      );
    relay = await RelayHarness.start(_relay, storage: dir);
    store = await StoreHarness.of(relay);
    expect(file.existsSync(), isFalse);
    expect(File('${file.path}.migrated').existsSync(), isTrue);
    final records = await asked({'target': TomSecretsAuditTargets.invitation});
    expect(records.single['event'], 'invitation_used');
    expect(records.single['key'], 'inv1');
    expect(records.single['at'], startsWith('2026-11-30T10:00:00'));
  });
}

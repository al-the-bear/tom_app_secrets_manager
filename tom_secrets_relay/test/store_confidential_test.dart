// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** A confidential VM's slot key released by the tsm server
/// (protocol.md 6.11): a client admin keeps the escrow in a realm, which
/// is never answered back; a release needs a single-use challenge; evidence
/// that does not hold is refused with its reason; every escrow and refusal
/// is in the realm's audit; `store.confidential` is read. The release of a
/// real report is tested in the service's suite against this server. Demo
/// data only.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_secrets_attestation/tom_secrets_attestation.dart';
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
      'realm': 'cvm',
      'storage': 'local',
      'devices': await store.deviceList(admin, 'acme', 'cvm', 'p.kdbx', [
        admin.entry('write', role: 'approver'),
      ]),
    });
  });
  tearDown(() => relay.stop());

  final expectation = TomSecretsConfidentialExpectation(
    platform: TomSecretsConfidentialPlatform.sevSnp,
    current: 'measurement:${'ab' * 48}',
    currentVersion: '0.131.0',
    slotSecret: Uint8List.fromList(List.filled(32, 7)),
  );

  test('the escrow is kept and never answered back; a release needs a '
      'challenge, used once; evidence that does not hold is refused; the '
      'realm\'s audit has both', () async {
    final noKey = await store.adminRequest(admin, 'acme', {
      'op': 'confidential.set',
      'realm': 'cvm',
      'host': 'web1',
      'expectation': {...expectation.toJson()}..remove('slotSecret'),
    });
    expect(noKey['kind'], 'malformed');
    final unknownRealm = await store.adminRequest(admin, 'acme', {
      'op': 'confidential.set',
      'realm': 'other',
      'host': 'web1',
      'expectation': expectation.toJson(),
    });
    expect(unknownRealm['kind'], 'not_found');

    final set = await store.adminRequest(admin, 'acme', {
      'op': 'confidential.set',
      'realm': 'cvm',
      'host': 'web1',
      'expectation': expectation.toJson(),
    });
    expect(set['op'], 'confidential.done');
    final kept = set['confidential']! as Map;
    expect(kept['escrowed'], isTrue);
    expect(kept.containsKey('slotSecret'), isFalse);
    final listed = await store.adminRequest(admin, 'acme', {
      'op': 'confidential.list',
    });
    final servers = (listed['servers']! as List).cast<Map>();
    expect(servers.single['host'], 'web1');
    expect(jsonEncode(listed), isNot(contains('slotSecret')));

    Map<String, Object?> release(String nonce) => {
      'op': 'confidential.release',
      'client': 'acme',
      'realm': 'cvm',
      'host': 'web1',
      'nonce': nonce,
      'platform': 'sev-snp',
      'evidence': base64.encode(List.filled(64, 1)),
      'recipient': 'age1pq1demo',
      'version': '0.131.0',
    };

    final unasked = await store.post(
      '/v1/confidential/release',
      release('AAAA'),
    );
    expect(unasked.status, 403);
    expect((unasked.json['details']! as Map)['reason'], 'challenge');

    final challenge = await store.post('/v1/confidential/challenge', {
      'op': 'confidential.challenge',
    });
    expect(challenge.status, 200);
    expect(challenge.json['op'], 'confidential.challenged');
    expect(challenge.json['server'], store.server);
    final nonce = challenge.json['nonce']! as String;
    final refused = await store.post(
      '/v1/confidential/release',
      release(nonce),
    );
    expect(refused.status, 403, reason: '${refused.json}');
    expect(refused.json['kind'], 'denied');
    final reason = (refused.json['details']! as Map)['reason'];
    expect(reason, 'format', reason: 'a report too short to read');
    final again = await store.post('/v1/confidential/release', release(nonce));
    expect((again.json['details']! as Map)['reason'], 'challenge');

    final removed = await store.adminRequest(admin, 'acme', {
      'op': 'confidential.remove',
      'realm': 'cvm',
      'host': 'web1',
    });
    expect(removed['removed'], isTrue);

    final audit = await store.ownerRequest({
      'op': 'owner.audit',
      'target': 'realm',
      'key': 'acme/cvm',
    });
    final events = [
      for (final r in audit['records']! as List) (r as Map)['event'],
    ];
    expect(
      events,
      containsAll([
        'confidential_set',
        'confidential_refused:$reason',
        'confidential_removed',
      ]),
    );
    expect(
      jsonEncode(audit),
      isNot(contains(base64.encode(List.filled(32, 7)))),
    );
  });

  test('store.confidential is read: other services and roots, a URL that '
      'is none or a fingerprint that is no SHA-256 refused', () {
    final c = TomSecretsConfidentialReleaseConfig.fromMap({
      'kds': 'https://kds.example',
      'pcs': 'https://pcs.example',
      'amdArks': {'Milan': 'a' * 64},
      'tdxRoots': ['b' * 64],
    });
    expect(c.kds, Uri.parse('https://kds.example'));
    expect(c.pcs, Uri.parse('https://pcs.example'));
    expect(c.amdArks, {'Milan': 'a' * 64});
    expect(c.tdxRoots, {'b' * 64});
    expect(TomSecretsConfidentialReleaseConfig.fromMap(null).kds, isNull);
    for (final bad in [
      {'kds': 'ftp://kds.example'},
      {
        'amdArks': {'Milan': 'zz'},
      },
      {
        'tdxRoots': ['short'],
      },
    ]) {
      expect(
        () => TomSecretsConfidentialReleaseConfig.fromMap(bad),
        throwsA(isA<TomSecretsRelayConfigException>()),
        reason: '$bad',
      );
    }
  });
}

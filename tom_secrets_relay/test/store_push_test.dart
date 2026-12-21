// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** A realm's subscriptions and its audit (protocol.md 6.17): a
/// write on one device reaches another device's subscription within a
/// second; every head read, fetch, write and refusal is recorded with the
/// device, the vault, the version and the address, chained and signed, and
/// pushed to the client admins, who acknowledge it; a revoked device is
/// told and its subscription closed at once, and its later tries are
/// refused and recorded; a device without access to a vault hears nothing
/// of it; the keepalive carries a subscription past a proxy's idle timeout.
/// The GitHub realms' pushes are in `github_realms_test.dart`. Demo data
/// only.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_secrets_age/tom_secrets_age.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'push_support.dart';
import 'relay_harness.dart';
import 'store_harness.dart';

const _relay = TomSecretsRelayConfig(
  mode: TomSecretsRelayMode.open,
  requestsPerSecond: 1000,
  requestsPerMinute: 100000,
  requestsPerDay: 1000000,
  keepaliveInterval: Duration(milliseconds: 300),
);

void main() {
  late RelayHarness relay;
  late StoreHarness store;
  late StoreDevice admin, laptop, phone, other;
  late Uint8List identity;

  setUp(() async {
    relay = await RelayHarness.start(_relay);
    store = await StoreHarness.of(relay);
    identity = base64.decode(
      '${(RelayHarness.json((await relay.send('GET', '/v1/identity')).body)! as Map)['identity']}',
    );
    admin = await StoreDevice.make('mbp', 1);
    laptop = await StoreDevice.make('laptop', 2);
    phone = await StoreDevice.make('phone', 3);
    other = await StoreDevice.make('other', 4);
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
    final created = await store.adminRequest(admin, 'acme', {
      'op': 'store.realm.create',
      'realm': 'main',
      'storage': 'local',
      'devices': await store.deviceList(admin, 'acme', 'main', 'p.kdbx', [
        admin.entry('write', role: 'approver'),
        laptop.entry('write'),
        phone.entry('read'),
      ]),
    });
    expect(created['op'], isNot('error'), reason: '$created');
    final s = await store.session(admin, 'acme', 'main');
    final list = await store.op(s, {
      'op': 'store.devices.set',
      'client': 'acme',
      'realm': 'main',
      'list': await store.deviceList(admin, 'acme', 'main', 'q.kdbx', [
        admin.entry('write', role: 'approver'),
        other.entry('write'),
      ]),
    });
    expect(list['op'], isNot('error'), reason: '$list');
  });
  tearDown(() => relay.stop());

  Uri subscribeUrl() => relay.ws('/v1/store/subscribe');

  test('a write on one device reaches another device by push within a '
      'second; a device without access hears nothing of it', () async {
    final laptopSession = await store.session(laptop, 'acme', 'main');
    final phoneSession = await store.session(phone, 'acme', 'main');
    final otherSession = await store.session(other, 'acme', 'main');
    final phonePush = await PushClient.connect(subscribeUrl(), phoneSession);
    final otherPush = await PushClient.connect(subscribeUrl(), otherSession);
    addTearDown(phonePush.close);
    addTearDown(otherPush.close);
    final hello = await phonePush.next((e) => e['op'] == 'store.subscribed');
    expect(hello['realm'], 'main');
    expect(hello.containsKey('audit'), isFalse, reason: 'not an admin');

    final started = DateTime.now();
    final w = await store.write(
      laptop,
      laptopSession,
      'acme',
      'main',
      'p.kdbx',
      1,
      utf8.encode('demo v1'),
    );
    expect(w.answer['op'], 'store.written', reason: '${w.answer}');
    final pushed = await phonePush.next(
      (e) => e['kind'] == 'head',
      timeout: const Duration(seconds: 1),
    );
    expect(DateTime.now().difference(started).inMilliseconds, lessThan(1000));
    final head = (pushed['head']! as Map).cast<String, Object?>();
    expect(head['vault'], 'p.kdbx');
    expect(head['version'], '1');
    expect(head['blob'], w.answer['blob']);
    expect(head['writer'], 'laptop');
    expect(
      await otherPush.arrives((e) => e['kind'] == 'head'),
      isFalse,
      reason: 'other does not read p.kdbx',
    );
  });

  test('a fetch, a head read, a write and a refusal are audited with the '
      'device, vault, version and address, chained, signed and pushed to '
      'the client admin, who acknowledges them', () async {
    final adminSession = await store.session(admin, 'acme', 'main');
    final adminPush = await PushClient.connect(subscribeUrl(), adminSession);
    addTearDown(adminPush.close);
    final hello = await adminPush.next((e) => e['op'] == 'store.subscribed');
    final audit = (hello['audit']! as Map).cast<String, Object?>();
    // The device list set in setUp is recorded already, unacknowledged.
    final backlog = await adminPush.next((e) => e['kind'] == 'audit');
    expect(
      (backlog['records']! as List).cast<Map>().map((r) => r['event']),
      contains('devices_set'),
    );
    expect(audit['acknowledged'], 0);

    final laptopSession = await store.session(laptop, 'acme', 'main');
    final w = await store.write(
      laptop,
      laptopSession,
      'acme',
      'main',
      'p.kdbx',
      1,
      utf8.encode('demo v1'),
    );
    await store.op(laptopSession, {
      'op': 'store.head',
      'client': 'acme',
      'realm': 'main',
    });
    final blob = w.answer['blob']! as String;
    expect(
      (await relay.send(
        'GET',
        '/v1/store/blobs/acme/main/$blob',
        headers: {'authorization': 'Tsm $laptopSession'},
      )).status,
      200,
    );
    // laptop has no access to q.kdbx: refused.
    final refused = await store.op(laptopSession, {
      'op': 'store.history',
      'client': 'acme',
      'realm': 'main',
      'vault': 'q.kdbx',
    });
    expect(refused['op'], 'error');

    final events = <String>[];
    final records = <Map<String, Object?>>[];
    Map<String, Object?>? lastHead;
    await adminPush.next((e) {
      if (e['kind'] != 'audit') return false;
      for (final r in (e['records']! as List).cast<Map>()) {
        if (records.any((x) => x['seq'] == r['seq'])) continue;
        records.add(r.cast<String, Object?>());
        events.add('${r['event']}');
      }
      lastHead = (e['auditHead']! as Map).cast<String, Object?>();
      return events.contains('refused');
    });
    records.sort((a, b) => (a['seq']! as int).compareTo(b['seq']! as int));
    expect(
      events,
      containsAllInOrder(['written', 'head', 'fetched', 'refused']),
    );
    final written = records.firstWhere((r) => r['event'] == 'written');
    expect(written['device'], 'laptop');
    expect(written['keyId'], laptop.key.keyId);
    expect(written['vault'], 'p.kdbx');
    expect(written['version'], '1');
    expect(written['address'], '127.0.0.1');
    final fetched = records.firstWhere((r) => r['event'] == 'fetched');
    expect(fetched['vault'], 'p.kdbx');
    expect(fetched['version'], '1');
    expect(fetched['address'], '127.0.0.1');
    expect(fetched.containsKey('blob'), isFalse, reason: 'never a blob');
    final head = records.firstWhere((r) => r['event'] == 'head');
    expect(head['vaults'], [
      {'vault': 'p.kdbx', 'version': '1'},
    ]);
    final no = records.firstWhere((r) => r['event'] == 'refused');
    expect(no['op'], 'store.history');
    expect(no['reason'], 'not_listed');
    expect(no['vault'], 'q.kdbx');

    // The whole chain verifies against the pinned identity key.
    final all = await store.op(adminSession, {
      'op': 'store.audit',
      'client': 'acme',
      'realm': 'main',
    });
    final chain = [
      for (final r in all['records']! as List)
        (r as Map).cast<String, Object?>(),
    ];
    final checked = await tomSecretsCheckStoreAudit(
      records: chain,
      head: (all['auditHead']! as Map).cast<String, Object?>(),
      identity: identity,
      client: 'acme',
      realm: 'main',
    );
    expect(checked.isValid, isTrue, reason: '$checked');
    expect(lastHead, isNotNull);

    // Acknowledged: a new subscription carries only what came after.
    adminPush.send({'op': 'store.audit.ack', 'upTo': chain.last['seq']});
    await adminPush.close();
    // Wait until the acknowledgement is taken.
    for (var i = 0; i < 50; i++) {
      if (relay.app.state.store!
              .realmAudit('acme', 'main')
              .acknowledged('mbp/${admin.key.keyId}') ==
          chain.last['seq']) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final again = await PushClient.connect(subscribeUrl(), adminSession);
    addTearDown(again.close);
    final hello2 = await again.next((e) => e['op'] == 'store.subscribed');
    expect((hello2['audit']! as Map)['acknowledged'], chain.last['seq']);
    expect(
      await again.arrives((e) => e['kind'] == 'audit'),
      isFalse,
      reason: 'nothing unacknowledged',
    );

    // A device that is no client admin reads no audit.
    final notAdmin = await store.op(laptopSession, {
      'op': 'store.audit',
      'client': 'acme',
      'realm': 'main',
    });
    expect(notAdmin['op'], 'error');
  });

  test('a revoked device is told and its subscription closed at once; its '
      'later tries are refused and reach the client admin', () async {
    final adminSession = await store.session(admin, 'acme', 'main');
    final phoneSession = await store.session(phone, 'acme', 'main');
    final adminPush = await PushClient.connect(subscribeUrl(), adminSession);
    final phonePush = await PushClient.connect(subscribeUrl(), phoneSession);
    addTearDown(adminPush.close);
    addTearDown(phonePush.close);
    await phonePush.next((e) => e['op'] == 'store.subscribed');

    final started = DateTime.now();
    final changed = await store.op(adminSession, {
      'op': 'store.devices.set',
      'client': 'acme',
      'realm': 'main',
      'list': await store.deviceList(admin, 'acme', 'main', 'p.kdbx', [
        admin.entry('write', role: 'approver'),
        laptop.entry('write'),
      ], version: 2),
    });
    expect(changed['op'], isNot('error'), reason: '$changed');
    await phonePush.next((e) => e['kind'] == 'revoked');
    expect(await phonePush.closed, 4401);
    expect(DateTime.now().difference(started).inSeconds, lessThan(3));

    final tried = await store.op(phoneSession, {
      'op': 'store.head',
      'client': 'acme',
      'realm': 'main',
    });
    expect(tried['op'], 'error');
    final alert = await adminPush.next(
      (e) =>
          e['kind'] == 'audit' &&
          (e['records']! as List).cast<Map>().any(
            (r) => r['event'] == 'refused' && r['device'] == 'phone',
          ),
    );
    final record = (alert['records']! as List).cast<Map>().firstWhere(
      (r) => r['event'] == 'refused',
    );
    expect(record['reason'], 'not_listed');
    final set = await adminPush.next(
      (e) =>
          e['kind'] == 'audit' &&
          (e['records']! as List).cast<Map>().any(
            (r) => r['event'] == 'devices_set' && r['vault'] == 'p.kdbx',
          ),
    );
    final setRecord = (set['records']! as List).cast<Map>().firstWhere(
      (r) => r['event'] == 'devices_set' && r['vault'] == 'p.kdbx',
    );
    expect(setRecord['removed'], ['phone']);
  });

  test('the keepalive carries a subscription past a proxy\'s idle '
      'timeout', () async {
    final proxy = await IdleProxy.start(
      relay.port,
      const Duration(milliseconds: 900),
    );
    addTearDown(proxy.close);
    final phoneSession = await store.session(phone, 'acme', 'main');
    final push = await PushClient.connect(
      Uri.parse('ws://127.0.0.1:${proxy.listening}/v1/store/subscribe'),
      phoneSession,
    );
    addTearDown(push.close);
    await push.next((e) => e['op'] == 'store.subscribed');
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    expect(proxy.closedIdle, 0);
    expect(push.pings, greaterThanOrEqualTo(5));
    final laptopSession = await store.session(laptop, 'acme', 'main');
    await store.write(
      laptop,
      laptopSession,
      'acme',
      'main',
      'p.kdbx',
      1,
      utf8.encode('demo v1'),
    );
    expect(await push.arrives((e) => e['kind'] == 'head'), isTrue);
  });

  test('a subscription without a session is refused', () async {
    expect(
      () => PushClient.connect(subscribeUrl(), 'not-a-token'),
      throwsA(anything),
    );
  });
}

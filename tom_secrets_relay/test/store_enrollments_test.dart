// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** Enrollment requests through the store server (protocol.md
/// 6.27): `POST /v1/enroll` keeps a request signed by the key it names for
/// the client's admins, posting it again answers its state, a request not
/// signed so or for an unknown realm is refused; the client admins list
/// and answer it (`store.enrollments`, `store.enroll.answer`), another
/// device cannot; the machine reads the answer and its group key file's
/// locator from `POST /v1/enroll/status`. Demo data only.
library;

import 'dart:convert';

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

/// A request of [device] for `web-api`, signed by [key].
Future<Map<String, Object?>> _request(
  TomSecretsApproverKey key,
  String device,
) => tomSecretsSignWorkload(key, TomSecretsWorkloadLabels.enrollRequest, {
  'format': 'tsm-enrollment-request',
  'version': 1,
  'group': 'web-api',
  'device': device,
  'identity': base64.encode(List.filled(64, 3)),
  'approverKey': key.publicKey.toJson(),
  'slotKey': base64.encode(List.filled(32, 4)),
  'platform': 'linux',
  'versions': {'service': '0.83.0', 'protocol': 1, 'state': 1},
  'created': storeTime(),
  'nonce': base64.encode(List.filled(16, 5)),
  'proof': {'kind': 'none'},
});

void main() {
  late RelayHarness relay;
  late StoreHarness store;
  late StoreDevice admin;
  late StoreDevice laptop;

  setUp(() async {
    relay = await RelayHarness.start(_relay);
    store = await StoreHarness.of(relay);
    admin = await StoreDevice.make('mbp', 1);
    laptop = await StoreDevice.make('laptop', 2);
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
        laptop.entry('read'),
      ]),
    });
  });
  tearDown(() => relay.stop());

  test('a request is kept for the client admins, answered, and its state '
      'read by the machine', () async {
    final machine = await StoreDevice.make('web-api-1', 9);
    final request = await _request(machine.key, 'web-api-1');
    final posted = await store.post('/v1/enroll', {
      'op': 'enroll.request',
      'request': request,
      'client': 'acme',
      'realm': 'main',
    });
    expect(posted.status, 200, reason: '${posted.json}');
    expect(posted.json['op'], 'enroll.accepted');
    expect(posted.json['state'], 'waiting');
    final id = posted.json['id']! as String;
    expect(id, matches(RegExp(r'^[0-9a-f]{32}$')));

    // Posted again: the same request, its state.
    final again = await store.post('/v1/enroll', {
      'op': 'enroll.request',
      'request': request,
      'client': 'acme',
      'realm': 'main',
    });
    expect(again.json['id'], id);

    final waiting = await store.post('/v1/enroll/status', {
      'op': 'enroll.status',
      'id': id,
    });
    expect(waiting.json, {'op': 'enroll.state', 'id': id, 'state': 'waiting'});

    // Another device of the realm does not see the client's requests.
    final other = await store.session(laptop, 'acme', 'main');
    final refused = await store.op(other, {
      'op': 'store.enrollments',
      'client': 'acme',
      'realm': 'main',
    });
    expect(refused['kind'], 'denied');

    final s = await store.session(admin, 'acme', 'main');
    final listed = await store.op(s, {
      'op': 'store.enrollments',
      'client': 'acme',
      'realm': 'main',
    });
    expect(listed['op'], 'store.enrollmentList');
    final requests = (listed['requests']! as List).cast<Map>();
    expect(requests.single['id'], id);
    expect((requests.single['request']! as Map)['device'], 'web-api-1');

    final answered = await store.op(s, {
      'op': 'store.enroll.answer',
      'client': 'acme',
      'realm': 'main',
      'id': id,
      'decision': 'approve',
      'groupKeys': 'github:acme/tsm-web-api/hosts/groups/web-api.tsmx',
    });
    expect(answered['state'], 'approved');
    final state = await store.post('/v1/enroll/status', {
      'op': 'enroll.status',
      'id': id,
    });
    expect(state.json['state'], 'approved');
    expect(
      state.json['groupKeys'],
      'github:acme/tsm-web-api/hosts/groups/web-api.tsmx',
    );
    // Answered: no longer listed.
    final after = await store.op(s, {
      'op': 'store.enrollments',
      'client': 'acme',
      'realm': 'main',
    });
    expect(after['requests'], isEmpty);

    // A second machine refused.
    final second = await store.post('/v1/enroll', {
      'op': 'enroll.request',
      'request': await _request(
        (await StoreDevice.make('web-api-2', 11)).key,
        'web-api-2',
      ),
      'client': 'acme',
      'realm': 'main',
    });
    final secondId = second.json['id']! as String;
    await store.op(s, {
      'op': 'store.enroll.answer',
      'client': 'acme',
      'realm': 'main',
      'id': secondId,
      'decision': 'refuse',
    });
    final refusedState = await store.post('/v1/enroll/status', {
      'op': 'enroll.status',
      'id': secondId,
    });
    expect(refusedState.json['state'], 'refused');
    expect(refusedState.json.containsKey('groupKeys'), isFalse);
  });

  test('refused: a request not signed by the key it names, an unknown realm, '
      'an approval without the key file, an unknown id', () async {
    final machine = await StoreDevice.make('web-api-1', 9);
    final tampered = {
      ...await _request(machine.key, 'web-api-1'),
      'device': 'web-api-evil',
    };
    final forged = await store.post('/v1/enroll', {
      'op': 'enroll.request',
      'request': tampered,
      'client': 'acme',
      'realm': 'main',
    });
    expect(forged.status, 403);
    expect((forged.json['details']! as Map)['reason'], 'signature');

    final noRealm = await store.post('/v1/enroll', {
      'op': 'enroll.request',
      'request': await _request(machine.key, 'web-api-1'),
      'client': 'acme',
      'realm': 'other',
    });
    expect(noRealm.status, 404);

    final unknown = await store.post('/v1/enroll/status', {
      'op': 'enroll.status',
      'id': '0' * 32,
    });
    expect(unknown.status, 404);

    final posted = await store.post('/v1/enroll', {
      'op': 'enroll.request',
      'request': await _request(machine.key, 'web-api-1'),
      'client': 'acme',
      'realm': 'main',
    });
    final s = await store.session(admin, 'acme', 'main');
    final noKeyFile = await store.op(s, {
      'op': 'store.enroll.answer',
      'client': 'acme',
      'realm': 'main',
      'id': posted.json['id'],
      'decision': 'approve',
    });
    expect(noKeyFile['kind'], 'malformed');
  });
}

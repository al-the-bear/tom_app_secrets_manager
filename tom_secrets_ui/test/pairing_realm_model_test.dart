// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Pairing model giving from one realm (protocol.md 6.15, 9.8): every
/// request of the pairing names the realm, so the bundle is that realm's;
/// a device paired into a realm on a tsm server goes into the realm's
/// device lists with its own store keys, into the admin list only when the
/// giver chose it. Demo keys only.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 400 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  expect(done(), isTrue);
}

void main() {
  late FakeService service;
  late TomSecretsServiceConnection connection;
  late TomSecretsPairingPeerKeys giverKeys;
  late TomSecretsPairingPeerKeys receiverKeys;
  late TomSecretsRealmDeviceKeys store;

  setUpAll(() async {
    final giver = TomSecretsTrust.create('mbp');
    giverKeys = TomSecretsPairingPeerKeys(
      linkKey: (await giver.linkKey()).publicKey,
      approverKey: (await giver.approverKey()).publicKey,
      realmName: 'work',
    );
    final receiver = TomSecretsTrust.create('bigbeast');
    store = await TomSecretsRealmDeviceKeys.generate();
    receiverKeys = TomSecretsPairingPeerKeys(
      linkKey: (await receiver.linkKey()).publicKey,
      approverKey: (await receiver.approverKey()).publicKey,
      storeKeys: TomSecretsPairingStoreKeys(
        approverKey: store.approver.publicKey,
        slotKey: store.slot.publicKey.toBase64(),
      ),
    );
  });

  setUp(() async {
    service = FakeService(await demoStores())
      ..pairIdentity = {'device': 'mbp', ...giverKeys.toJson()};
    connection = TomSecretsServiceConnection(FakeHost(service));
    await connection.connect();
    await connection.unlock(demoPassword);
  });

  test('every request names the realm; the receiver\'s store keys go to '
      'pair.record, the admin list only as chosen', () async {
    final m =
        TomSecretsPairingModel(
            connection,
            addresses: () async => [InternetAddress.loopbackIPv4],
            allowLoopback: true,
          )
          ..realm = 'work'
          ..storeAdmin = true;
    addTearDown(m.dispose);
    await m.open();
    expect(m.stage, TomSecretsPairingStage.waiting, reason: '${m.message}');
    // The QR code names the realm it gives (protocol.md 9.8).
    final shown = TomSecretsPairingInvitation.parse(m.invitation!.text);
    expect(shown.realm, 'work');
    expect(shown.server, isNull);
    final received = tomSecretsReceivePairingAt(
      '127.0.0.1',
      m.port!,
      code: m.code!,
      device: 'bigbeast',
      keysFor: (_, bundle) async {
        expect(bundle.giverKeys.realmName, 'work');
        return receiverKeys;
      },
    );
    await _until(() => m.stage == TomSecretsPairingStage.choosing);
    m.confirm();
    await received;
    await _until(() => m.stage == TomSecretsPairingStage.paired);
    final ops = {'pair.identity', 'vaultKeys', 'pair.record'};
    final sent = [
      for (final r in service.requests)
        if (ops.contains(r['op'])) r,
    ];
    expect(sent.map((r) => r['op']).toSet(), ops);
    for (final r in sent) {
      expect(r['realm'], 'work', reason: '${r['op']}');
    }
    expect(service.pairRecords.last['store'], {
      ...receiverKeys.storeKeys!.toJson(),
      'admin': true,
    });
  });
}

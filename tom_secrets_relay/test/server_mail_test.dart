// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// A read-only server's mail through this relay (protocol.md 6.14), end to
// end with the real client (TomSecretsServerRelay): the server puts its
// signed waiting requests and an audit batch into an approver device's
// mailbox, named by the device's slot key as an `age` recipient, with the
// instance token its key file carries; the approver lists, fetches, opens
// and deletes them with the proof of its slot key, as its service does,
// and verifies the requests under the server's approver key. Another
// device sees nothing of it; without the token the put is refused. The
// relay needs nothing new for a device: its mailbox takes any hybrid
// recipient, a member key's or a slot key's. Demo keys and data only.
@TestOn('vm')
@Timeout(Duration(minutes: 2))
library;

import 'dart:math';

import 'package:test/test.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';

const _token = 'servers-token-0123456789';

Future<TomSecretsApproverKey> _approverKey(int seed) {
  final r = Random(seed);
  List<int> bytes() => [for (var i = 0; i < 32; i++) r.nextInt(256)];
  return TomSecretsApproverKey.fromSeeds(bytes(), bytes());
}

void main() {
  late RelayHarness relay;
  late TomSecretsRelayId relayId;
  late TomSecretsSlotKeyPair mbp;
  late TomSecretsSlotKeyPair legion;
  late TomSecretsApproverKey srv;

  setUpAll(() async {
    mbp = await TomSecretsSlotKeyPair.generate();
    legion = await TomSecretsSlotKeyPair.generate();
    srv = await _approverKey(3);
  });

  setUp(() async {
    relay = await RelayHarness.start(
      const TomSecretsRelayConfig(
        requestsPerSecond: 10000,
        requestsPerMinute: 10000,
        requestsPerDay: 100000,
        tokens: {'servers': _token},
      ),
    );
    addTearDown(relay.stop);
    relayId = TomSecretsRelayId.parse('tsm:http://127.0.0.1:${relay.port}');
  });

  Future<void> put(
    TomSecretsServerRelay server,
    TomSecretsServerMail mail,
  ) async => server.put(
    TomSecretsMailboxItem(
      recipient: tomSecretsSlotMailbox(mbp.publicKey),
      itemId: tomSecretsNewInboxName(now: DateTime.now()),
      bytes: await tomSecretsSealServerMail(mail, to: mbp.publicKey),
      expires: DateTime.now().add(tomSecretsInboxExpiry),
    ),
  );

  test('the waiting requests and an audit batch reach the approver device '
      'only, and are deleted once taken', () async {
    final server = TomSecretsServerRelay(relayId, token: _token);
    addTearDown(server.close);
    final waiting = await tomSecretsSignWaiting(
      host: 'srv',
      requests: [
        {
          'approvalId': 'a1',
          'approvalCode': 'ABCDEFGHIJ',
          'expires': '2099-01-01T00:00:00.000Z',
        },
      ],
      published: DateTime.now(),
      signer: srv,
    );
    await put(
      server,
      TomSecretsServerMail.waiting('srv', waiting, sent: DateTime.now()),
    );
    await put(
      server,
      TomSecretsServerMail.audit(
        'srv',
        [
          TomSecretsAuditEntry.after(0, tomSecretsAuditGenesis, {'x': 1}),
        ],
        const [],
        sent: DateTime.now(),
      ),
    );

    final approver = TomSecretsServerRelay(relayId);
    addTearDown(approver.close);
    final me = await tomSecretsSlotMemberKey(mbp);
    addTearDown(me.dispose);
    final items = await approver.list(me);
    expect(items, hasLength(2));
    final kinds = <TomSecretsServerMailKind>[];
    for (final item in items) {
      final mail = await tomSecretsOpenServerMail(
        await approver.fetch(me, item.itemId),
        me: me,
      );
      kinds.add(mail.kind);
      if (mail.kind == TomSecretsServerMailKind.waiting) {
        final list = await tomSecretsVerifyWaiting(
          mail.waiting!,
          host: 'srv',
          hostKey: srv.publicKey,
        );
        expect(list.requests.single['approvalCode'], 'ABCDEFGHIJ');
      }
      await approver.delete(me, item.itemId);
    }
    expect(kinds.toSet(), {
      TomSecretsServerMailKind.waiting,
      TomSecretsServerMailKind.audit,
    });
    expect(await approver.list(me), isEmpty);

    // Another device's mailbox is its own: empty.
    final other = await tomSecretsSlotMemberKey(legion);
    addTearDown(other.dispose);
    expect(await approver.list(other), isEmpty);
  });

  test('without the instance token the put is refused', () async {
    final server = TomSecretsServerRelay(relayId);
    addTearDown(server.close);
    await expectLater(
      put(
        server,
        TomSecretsServerMail.withdrawn('srv', ['a1'], sent: DateTime.now()),
      ),
      throwsA(isA<TomSecretsRelayException>()),
    );
  });
}

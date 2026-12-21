// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** tom_secrets_core's owner client (the desktop app's owner
/// screens) against a real tsm server with two owner keys and threshold 2
/// (protocol.md 6.18, 6.26): the server looked up by its words, a read with
/// one signature, a change kept as a proposal, the proposal read by the
/// other owner with who proposed it and signed by it (applied), a
/// suspension proposed and applied, the invitations read, a second
/// signature of the same key refused, and a pinned key that does not match refused
/// before anything is sent. Demo keys only.
library;

import 'package:test/test.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart'
    show
        TomSecretsOwnerClient,
        TomSecretsOwnerServerInfo,
        TomSecretsOwnerSigningKey,
        TomSecretsStoreClientException;
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';

void main() {
  late TomSecretsOwnerSigningKey operator, client, stranger;
  late RelayHarness relay;
  late Uri address;

  setUpAll(() async {
    operator = await TomSecretsOwnerSigningKey.generate();
    client = await TomSecretsOwnerSigningKey.generate();
    stranger = await TomSecretsOwnerSigningKey.generate();
  });

  tearDownAll(() {
    operator.dispose();
    client.dispose();
    stranger.dispose();
  });

  setUp(() async {
    relay = await RelayHarness.start(
      const TomSecretsRelayConfig(
        mode: TomSecretsRelayMode.open,
        requestsPerSecond: 1000,
        requestsPerMinute: 100000,
        requestsPerDay: 1000000,
      ),
      store: TomSecretsStoreConfig(
        enabled: true,
        ownerKeys: TomSecretsOwnerSet([
          TomSecretsOwnerKey('operator', operator.publicKey),
          TomSecretsOwnerKey('client', client.publicKey),
        ], 2),
      ),
    );
    address = Uri.parse('http://127.0.0.1:${relay.port}');
  });

  tearDown(() => relay.stop());

  test('two owners propose, read and sign owner requests', () async {
    final server = await TomSecretsOwnerClient.lookUp(address);
    final shown =
        (RelayHarness.json((await relay.send('GET', '/v1/identity')).body)!
            as Map);
    expect(server.fingerprint, shown['fingerprint']);
    expect(server.words, shown['words']);
    expect(server.owners.threshold, 2);
    expect(server.owners.labelOf(client.fingerprint), 'client');

    final asOperator = TomSecretsOwnerClient(server, operator);
    final asClient = TomSecretsOwnerClient(server, client);
    // A read needs one signature.
    expect(await asOperator.clients(), isEmpty);
    // So does a backup (it reads the store), which the list then names.
    expect(await asOperator.backups(), isEmpty);
    final backup = await asOperator.send({'op': 'owner.backup.run'});
    expect(backup.applied, isTrue);
    expect(
      [for (final b in await asOperator.backups()) b['file']],
      [backup.answer['file']],
    );

    // A change with one of two signatures waits as a proposal.
    final proposed = await asOperator.send({
      'op': 'owner.client.create',
      'client': 'acme',
      'name': 'Acme (demo)',
      'policy': {
        'maxRealms': 2,
        'storageKinds': ['local'],
      },
    });
    expect(proposed.applied, isFalse);
    expect(proposed.proposal!.needed, 1);
    expect(proposed.proposal!.signedBy(operator.fingerprint), isTrue);
    expect(await asOperator.clients(), isEmpty, reason: 'not applied yet');

    // The other owner reads what it does, who proposed it and until when.
    final waiting = await asClient.proposals();
    expect(waiting.owners.threshold, 2);
    final proposal = waiting.proposals.single;
    expect(proposal.op, 'owner.client.create');
    expect(proposal.request['client'], 'acme');
    expect(proposal.proposedBy, operator.fingerprint);
    expect(proposal.signerLabels, ['operator']);
    expect(proposal.signedBy(client.fingerprint), isFalse);
    expect(proposal.expires!.isAfter(DateTime.now()), isTrue);

    // The same key cannot sign twice.
    await expectLater(
      asOperator.cosign(proposal),
      throwsA(
        isA<TomSecretsStoreClientException>().having(
          (e) => e.reason,
          'reason',
          'signed',
        ),
      ),
    );

    // The second signature applies it.
    final applied = await asClient.cosign(proposal);
    expect(applied.applied, isTrue);
    expect(applied.answer['op'], 'owner.clientInfo');
    expect([for (final c in await asClient.clients()) c['client']], ['acme']);
    expect((await asOperator.proposals()).proposals, isEmpty);
    expect(await asOperator.realms(client: 'acme'), isEmpty);

    // A suspension proposed by the client's owner, applied by the
    // operator's signature; the invitations read with one signature.
    final suspend = await asClient.send({
      'op': 'owner.client.suspend',
      'client': 'acme',
      'suspended': true,
    });
    expect(suspend.applied, isFalse);
    final suspended = await asOperator.cosign(suspend.proposal!);
    expect(suspended.answer['state'], 'suspended');
    expect(await asOperator.invitations(client: 'acme'), isEmpty);
  });

  test('a key outside the owner set reads nothing', () async {
    final server = await TomSecretsOwnerClient.lookUp(address);
    await expectLater(
      TomSecretsOwnerClient(server, stranger).clients(),
      throwsA(
        isA<TomSecretsStoreClientException>().having(
          (e) => e.kind,
          'kind',
          'denied',
        ),
      ),
    );
  });

  test('a pinned identity key the server does not hold is refused before '
      'anything is sent', () async {
    final real = await TomSecretsOwnerClient.lookUp(address);
    final pinned = TomSecretsOwnerServerInfo(
      address: address,
      identity: stranger.publicKey,
      owners: real.owners,
    );
    await expectLater(
      TomSecretsOwnerClient(pinned, operator).clients(),
      throwsA(
        isA<TomSecretsStoreClientException>().having(
          (e) => e.kind,
          'kind',
          'service_key_changed',
        ),
      ),
    );
  });
}

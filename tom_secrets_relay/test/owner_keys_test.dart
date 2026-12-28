// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** K3 (protocol.md 6.26): the owner as two owner keys with
/// threshold 2 (an operator and a client). A change with one signature
/// stays a proposal and is not applied, a read needs one; the second
/// signature applies it; one key counts once and a key outside the set
/// counts not at all; an expired proposal is dropped; changing the owner
/// set needs the old threshold and drops the waiting proposals; the
/// proposals live in the store's database (kept across a restart, an older
/// server's file taken in once); the kept set wins over a changed
/// configuration; the owner command line proposes,
/// shows and signs. Demo keys only.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';

const _relay = TomSecretsRelayConfig(
  mode: TomSecretsRelayMode.open,
  requestsPerSecond: 1000,
  requestsPerMinute: 100000,
  requestsPerDay: 1000000,
);

void main() {
  late Directory keysDir;
  late TomSecretsCompositeKey operator, client, auditor;
  late RelayHarness relay;
  late String server;
  var now = DateTime.utc(2026, 12, 16, 9);

  TomSecretsOwnerSet twoOfTwo() => TomSecretsOwnerSet([
    TomSecretsOwnerKey('operator', operator.publicKey),
    TomSecretsOwnerKey('client', client.publicKey),
  ], 2);

  Future<RelayHarness> start({
    Directory? storage,
    TomSecretsOwnerSet? owners,
  }) async {
    final r = await RelayHarness.start(
      _relay,
      storage: storage,
      clock: () => now,
      store: TomSecretsStoreConfig(
        enabled: true,
        ownerKeys: owners ?? twoOfTwo(),
      ),
    );
    server =
        (RelayHarness.json((await r.send('GET', '/v1/identity')).body)!
                as Map)['fingerprint']!
            as String;
    return r;
  }

  Future<({int status, Map<String, Object?> json})> post(Object body) async {
    final r = await relay.send(
      'POST',
      '/v1/owner',
      body: utf8.encode(jsonEncode(body)),
    );
    return (
      status: r.status,
      json: (RelayHarness.json(r.body)! as Map).cast<String, Object?>(),
    );
  }

  Future<Map<String, Object?>> sign(
    TomSecretsCompositeKey key,
    Map<String, Object?> request,
  ) => TomSecretsStoreService.signOwnerRequest(key, server, request, now: now);

  /// [request] signed by every key of [signers], in one envelope.
  Future<Map<String, Object?>> signAll(
    List<TomSecretsCompositeKey> signers,
    Map<String, Object?> request,
  ) async {
    final first = await sign(signers.first, request);
    final bytes = TomSecretsStoreService.ownerRequestBytes(
      server,
      first['body']! as String,
      first['nonce']! as String,
      first['time']! as String,
    );
    return {
      ...first..remove('signature'),
      'signatures': [
        for (final k in signers)
          {
            'key': k.fingerprint,
            'signature': base64.encode(
              await k.sign(bytes, 'tsm-owner-request-v1'),
            ),
          },
      ],
    };
  }

  Map<String, Object?> create(String id) => {
    'op': 'owner.client.create',
    'client': id,
    'name': 'Demo $id',
    'policy': {
      'maxRealms': 1,
      'storageKinds': ['local'],
    },
  };

  Future<List<Object?>> clients(TomSecretsCompositeKey key) async =>
      ((await post(await sign(key, {'op': 'owner.clients'}))).json['clients']
              as List)
          .map((c) => (c as Map)['client'])
          .toList();

  Future<List<Map>> proposals(TomSecretsCompositeKey key) async =>
      ((await post(await sign(key, {'op': 'owner.proposals'})))
                  .json['proposals']!
              as List)
          .cast<Map>();

  setUpAll(() async {
    keysDir = await Directory.systemTemp.createTemp('tsm_owner_keys');
    operator = await TomSecretsServerKeys.makeKeyFile(
      p.join(keysDir.path, 'operator.json'),
    );
    client = await TomSecretsServerKeys.makeKeyFile(
      p.join(keysDir.path, 'client.json'),
    );
    auditor = await TomSecretsServerKeys.makeKeyFile(
      p.join(keysDir.path, 'auditor.json'),
    );
  });
  tearDownAll(() async {
    operator.dispose();
    client.dispose();
    auditor.dispose();
    await keysDir.delete(recursive: true);
  });

  setUp(() async {
    now = DateTime.utc(2026, 12, 16, 9);
    relay = await start();
  });
  tearDown(() => relay.stop());

  test('the identity names the owner set; the server makes no owner key of '
      'its own', () async {
    final id = RelayHarness.json(
      (await relay.send('GET', '/v1/identity')).body,
    ) as Map;
    final owners = id['owners'] as Map;
    expect(owners['threshold'], 2);
    expect((owners['keys'] as List).map((k) => (k as Map)['label']), [
      'operator',
      'client',
    ]);
    expect(
      File(p.join(relay.storage.path, 'store', 'keys', tomSecretsOwnerKeyFile))
          .existsSync(),
      isFalse,
    );
  });

  test('a change with one of two signatures stays pending and is not '
      'applied; a read needs one signature', () async {
    final r = await post(await sign(operator, create('acme')));
    expect(r.status, 200);
    expect(r.json['op'], 'owner.proposal');
    expect(r.json['needed'], 1);
    expect((r.json['signerLabels']! as List).single, 'operator');
    expect((r.json['signers']! as List).single, operator.fingerprint);
    expect((r.json['request']! as Map)['client'], 'acme');
    expect(await clients(client), isEmpty, reason: 'not applied');
    final waiting = await proposals(client);
    expect(waiting.single['id'], r.json['id']);
    expect(waiting.single['needed'], 1);
    expect(
      DateTime.parse(waiting.single['expires'] as String),
      now.add(const Duration(days: 7)),
    );
  });

  test('the second signature applies it', () async {
    final proposed = await post(await sign(operator, create('acme')));
    final waiting = (await proposals(client)).single.cast<String, Object?>();
    final applied = await post(
      await TomSecretsStoreService.cosignOwnerProposal(client, server, waiting),
    );
    expect(applied.json['op'], 'owner.clientInfo', reason: '${applied.json}');
    expect(await clients(operator), ['acme']);
    expect(await proposals(operator), isEmpty);
    final again = await post(
      await TomSecretsStoreService.cosignOwnerProposal(
        auditor,
        server,
        waiting,
      ),
    );
    expect(again.status, 404, reason: 'applied: ${proposed.json['id']}');
  });

  test('both signatures in one request apply it at once', () async {
    final r = await post(await signAll([operator, client], create('bravo')));
    expect(r.json['op'], 'owner.clientInfo', reason: '${r.json}');
    expect(await clients(client), ['bravo']);
  });

  test(
    'one key counts once; a key outside the set counts not at all',
    () async {
      final twice = await post(
        await signAll([operator, operator], create('x1')),
      );
      expect(twice.json['op'], 'owner.proposal');
      expect(twice.json['needed'], 1);
      final proposal = (await proposals(client)).single.cast<String, Object?>();
      final again = await post(
        await TomSecretsStoreService.cosignOwnerProposal(
          operator,
          server,
          proposal,
        ),
      );
      expect(again.status, 403);
      expect((again.json['details']! as Map)['reason'], 'signed');
      final stranger = await post(
        await TomSecretsStoreService.cosignOwnerProposal(
          auditor,
          server,
          proposal,
        ),
      );
      expect((stranger.json['details']! as Map)['reason'], 'bad_signature');
      final alone = await post(await sign(auditor, {'op': 'owner.clients'}));
      expect(alone.status, 403, reason: 'no owner key: not even a read');
      expect(await clients(client), isEmpty);
    },
  );

  test('an expired proposal is dropped', () async {
    await post(await sign(operator, create('late')));
    final proposal = (await proposals(client)).single.cast<String, Object?>();
    now = now.add(const Duration(days: 7, minutes: 1));
    expect(await proposals(client), isEmpty);
    final cosign = await post(
      await TomSecretsStoreService.cosignOwnerProposal(
        client,
        server,
        proposal,
      ),
    );
    expect(cosign.status, 404);
    expect(await clients(operator), isEmpty);
  });

  test('changing the owner set needs the old threshold and drops the '
      'waiting proposals', () async {
    await post(await sign(operator, create('pending')));
    final set = {
      'op': 'owner.keys.set',
      'keys': [
        for (final (label, key) in [
          ('operator', operator),
          ('client', client),
          ('auditor', auditor),
        ])
          {'label': label, 'publicKey': base64.encode(key.publicKey)},
      ],
      'threshold': 1,
    };
    final one = await post(await sign(client, set));
    expect(one.json['op'], 'owner.proposal', reason: 'one of two');
    final invalid = await post(
      await signAll([operator, client], {...set, 'threshold': 4}),
    );
    expect(invalid.status, 400);
    final changed = await post(await signAll([operator, client], set));
    expect(changed.json['op'], 'ok', reason: '${changed.json}');
    expect(changed.json['threshold'], 1);
    expect(changed.json['droppedProposals'], 2);
    expect(await proposals(auditor), isEmpty);
    // Threshold 1 of 3 now: the auditor alone applies a change.
    final r = await post(await sign(auditor, create('third')));
    expect(r.json['op'], 'owner.clientInfo');
    final kept = TomSecretsOwnerSet.load(
      p.join(relay.storage.path, 'store', 'keys'),
    )!;
    expect(kept.threshold, 1);
    expect(kept.keys.map((k) => k.label), ['operator', 'client', 'auditor']);
  });

  test('the waiting proposals live in the store\'s database: kept across a '
      'restart; an older server\'s owner-proposals.json is taken in once, '
      'kept as .migrated, and cosigned like any other', () async {
    final kept = await post(await sign(operator, create('kept')));
    await relay.stop(keepStorage: true);
    // A proposal as a server before the database kept it in its file.
    final envelope = await sign(operator, create('legacy'));
    final storeDir = p.join(relay.storage.path, 'store');
    final file = File(p.join(storeDir, tomSecretsOwnerProposalsFile));
    file.writeAsStringSync(
      jsonEncode({
        'version': 1,
        'proposals': [
          {
            'id': 'legacyproposal22',
            'body': envelope['body'],
            'nonce': envelope['nonce'],
            'time': envelope['time'],
            'signatures': {operator.fingerprint: envelope['signature']},
            'proposedBy': operator.fingerprint,
            'created': now.toIso8601String(),
            'expires': now.add(const Duration(days: 7)).toIso8601String(),
          },
          {
            'id': 'expiredproposal2',
            'body': envelope['body'],
            'nonce': envelope['nonce'],
            'time': envelope['time'],
            'signatures': {operator.fingerprint: envelope['signature']},
            'proposedBy': operator.fingerprint,
            'created': now.subtract(const Duration(days: 8)).toIso8601String(),
            'expires': now.subtract(const Duration(days: 1)).toIso8601String(),
          },
        ],
      }),
    );
    relay = await start(storage: relay.storage);
    expect(file.existsSync(), isFalse);
    expect(File('${file.path}.migrated').existsSync(), isTrue);
    final waiting = await proposals(client);
    expect(waiting.map((w) => w['id']), [kept.json['id'], 'legacyproposal22']);
    final legacy = waiting.last.cast<String, Object?>();
    expect((legacy['request']! as Map)['client'], 'legacy');
    final applied = await post(
      await TomSecretsStoreService.cosignOwnerProposal(client, server, legacy),
    );
    expect(applied.json['op'], 'owner.clientInfo', reason: '${applied.json}');
    expect(await clients(operator), ['legacy']);
    // Started again: nothing is taken in twice.
    await relay.stop(keepStorage: true);
    relay = await start(storage: relay.storage);
    expect((await proposals(client)).map((w) => w['id']), [kept.json['id']]);
  });

  test('at most 64 proposals wait at once; one more is refused '
      '(rate_limited, reason proposals)', () async {
    await relay.stop(keepStorage: true);
    final envelope = await sign(operator, create('many'));
    File(p.join(relay.storage.path, 'store', tomSecretsOwnerProposalsFile))
        .writeAsStringSync(
          jsonEncode({
            'version': 1,
            'proposals': [
              for (var i = 0; i < tomSecretsMaxOwnerProposals; i++)
                {
                  'id': 'p${i.toString().padLeft(15, 'a')}',
                  'body': envelope['body'],
                  'nonce': envelope['nonce'],
                  'time': envelope['time'],
                  'signatures': {operator.fingerprint: envelope['signature']},
                  'proposedBy': operator.fingerprint,
                  'created': now.toIso8601String(),
                  'expires': now.add(const Duration(days: 7)).toIso8601String(),
                },
            ],
          }),
        );
    relay = await start(storage: relay.storage);
    expect(await proposals(client), hasLength(tomSecretsMaxOwnerProposals));
    final refused = await post(await sign(operator, create('one-more')));
    expect(refused.status, 429, reason: '${refused.json}');
    expect((refused.json['details']! as Map)['reason'], 'proposals');
    expect(await proposals(client), hasLength(tomSecretsMaxOwnerProposals));
  });

  test('the kept owner set wins over a changed configuration', () async {
    await relay.stop(keepStorage: true);
    relay = await start(
      storage: relay.storage,
      owners: TomSecretsOwnerSet([
        TomSecretsOwnerKey('operator', operator.publicKey),
      ], 1),
    );
    final r = await post(await sign(operator, create('solo')));
    expect(r.json['op'], 'owner.proposal', reason: 'still 2 of 2');
  });

  test('the owner command line proposes, shows and signs', () async {
    RelayHarness.initialise();
    final configuration = TomSecretsRelayServerConfiguration([
      'port=${relay.port}',
      'host=127.0.0.1',
    ])..relaySettings = _relay.withStorage(relay.storage.path);
    Future<(int, String, String)> run(List<String> args) async {
      final out = StringBuffer();
      final err = StringBuffer();
      final code = await tomSecretsOwnerCommand(
        [...args, 'server=http://127.0.0.1:${relay.port}'],
        configuration,
        out: out,
        err: err,
      );
      return (code, '$out', '$err');
    }

    // The server's time is the test's clock: sign with the real one only
    // where the server checks it, so set the clock to now.
    now = DateTime.now().toUtc();
    final (code, out, err) = await run([
      'clients',
      'create',
      'cli-demo',
      'name=CLI Demo',
      'key=${p.join(keysDir.path, 'operator.json')}',
    ]);
    expect(code, 0, reason: '$out$err');
    expect(out, contains('waits for 1 more signature'));
    expect(err, contains(server), reason: 'the server\'s words shown');
    final id = RegExp(r'proposal ([a-z2-7]{16})').firstMatch(out)!.group(1)!;
    final shown = await run([
      'owner',
      'sign',
      id,
      'key=${p.join(keysDir.path, 'client.json')}',
    ]);
    expect(shown.$1, 2, reason: 'not signed without --yes');
    expect(shown.$2, contains('"client": "cli-demo"'));
    final signed = await run([
      'owner',
      'sign',
      id,
      '--yes',
      'key=${p.join(keysDir.path, 'client.json')}',
    ]);
    expect(signed.$1, 0, reason: '${signed.$2}${signed.$3}');
    expect(signed.$2, contains('owner.clientInfo'));
    final listed = await run([
      'owner',
      'proposals',
      'key=${p.join(keysDir.path, 'client.json')}',
    ]);
    expect(listed.$2, contains('no proposals waiting'));
    final keySet = await run([
      'owner',
      'keys',
      'set',
      'threshold=1',
      'operator=${p.join(keysDir.path, 'operator.json')}',
      'client=${base64.encode(client.publicKey)}',
      'key=${p.join(keysDir.path, 'operator.json')}',
    ]);
    expect(keySet.$2, contains('"op": "owner.keys.set"'));
    final generated = p.join(keysDir.path, 'new-owner.json');
    final keygen = await run(['owner', 'keygen', generated]);
    expect(keygen.$1, 0);
    expect(keygen.$2, contains('public key'));
    expect(
      (await run(['owner', 'keygen', generated])).$1,
      78,
      reason: 'an existing file is not overwritten',
    );
  });
}

// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The multi-tenant store over loopback (protocol.md 6.16 to 6.18):
/// two clients with realms of every storage kind (GitHub through the fake
/// GitHub server), devices authenticated by the signed single-use
/// challenge and the device lists, writes checked, owner requests signed,
/// isolation between clients.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_secrets_age/tom_secrets_age.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';

const _relay = TomSecretsRelayConfig(
  mode: TomSecretsRelayMode.open,
  requestsPerSecond: 1000,
  requestsPerMinute: 100000,
  requestsPerDay: 1000000,
);

/// A device: its name and approver key.
final class _Device {
  _Device(this.name, this.key);
  final String name;
  final TomSecretsApproverKey key;

  static Future<_Device> make(String name, int seed) async => _Device(
    name,
    await TomSecretsApproverKey.fromSeeds(
      List.filled(32, seed),
      List.filled(32, seed + 100),
    ),
  );

  Map<String, Object?> entry(String access, {String role = 'device'}) => {
    'device': name,
    'role': role,
    'access': access,
    'approverKey': key.publicKey.toJson(),
    'approverKeyId': key.keyId,
  };
}

String _time() =>
    DateTime.now().toUtc().toIso8601String().replaceFirst(RegExp(r'\.\d+'), '');

String _nonce() {
  final r = Random.secure();
  return base64.encode([for (var i = 0; i < 16; i++) r.nextInt(256)]);
}

void main() {
  late RelayHarness relay;
  late FakeGitHubServer github;
  late String server;
  late TomSecretsCompositeKey owner;
  late _Device adminA, phoneA, adminB, stranger;

  Future<({int status, Object? json})> post(
    String path,
    Object body, {
    String? session,
  }) async {
    final r = await relay.send(
      'POST',
      path,
      body: utf8.encode(jsonEncode(body)),
      headers: {'authorization': ?(session == null ? null : 'Tsm $session')},
    );
    return (status: r.status, json: RelayHarness.json(r.body));
  }

  Future<Map<String, Object?>> ownerRequest(
    Map<String, Object?> request, {
    TomSecretsCompositeKey? key,
  }) async {
    final env = await TomSecretsStoreService.signOwnerRequest(
      key ?? owner,
      server,
      request,
    );
    final r = await post('/v1/owner', env);
    return (r.json! as Map).cast<String, Object?>();
  }

  Future<Map<String, Object?>> adminRequest(
    _Device admin,
    String client,
    Map<String, Object?> body,
  ) async {
    final env = <String, Object?>{
      'client': client,
      'device': admin.name,
      'keyId': admin.key.keyId,
      'body': jsonEncode(body),
      'nonce': _nonce(),
      'time': _time(),
    };
    final signed = await tomSecretsSignStoreObject(
      admin.key,
      TomSecretsStoreLabels.request,
      {...env, 'server': server},
    );
    final r = await post(
      '/v1/store/ops',
      {'op': 'store.signed', ...signed}..remove('server'),
    );
    return (r.json! as Map).cast<String, Object?>();
  }

  Future<Map<String, Object?>> deviceList(
    _Device admin,
    String client,
    String realm,
    String vault,
    int version,
    List<Map<String, Object?>> devices,
  ) => tomSecretsSignStoreObject(admin.key, TomSecretsStoreLabels.devices, {
    'server': server,
    'client': client,
    'realm': realm,
    'vault': vault,
    'version': '$version',
    'devices': devices,
    'admin': admin.name,
    'issued': _time(),
  });

  /// A session of [device] in [client]/[realm], or the refusal.
  Future<({String? token, Map<String, Object?> answer})> open(
    _Device device,
    String client,
    String realm, {
    TomSecretsApproverKey? signWith,
    bool replay = false,
  }) async {
    final clientNonce = base64Url.encode(List.filled(32, 7));
    final c = await relay.send(
      'GET',
      '/v1/store/challenge?clientNonce=$clientNonce',
    );
    final challenge = (RelayHarness.json(c.body)! as Map)
        .cast<String, Object?>();
    final auth = {
      'client': client,
      'realm': realm,
      'device': device.name,
      'keyId': device.key.keyId,
      'nonce': challenge['nonce'],
      'clientNonce': challenge['clientNonce'],
      'time': _time(),
    };
    final signed = await tomSecretsSignStoreObject(
      signWith == null
          ? device.key
          : (await TomSecretsApproverKey.fromSeeds(
              List.filled(32, 99),
              List.filled(32, 98),
            )),
      TomSecretsStoreLabels.auth,
      {...auth, 'server': server},
    );
    final body = {'op': 'store.auth', ...signed}..remove('server');
    var r = await post('/v1/store/session', body);
    if (replay) r = await post('/v1/store/session', body);
    final answer = (r.json! as Map).cast<String, Object?>();
    return (token: answer['token'] as String?, answer: answer);
  }

  Future<Map<String, Object?>> write(
    _Device device,
    String session,
    String client,
    String realm,
    String vault,
    int version,
    List<int> bytes, {
    String previousBlob = '',
  }) async {
    final blob = tomSecretsBlobId(bytes);
    final put = await relay.send(
      'PUT',
      '/v1/store/blobs/$client/$realm/$blob',
      body: bytes,
      headers: {'authorization': 'Tsm $session'},
    );
    if (put.status != 200) {
      return (RelayHarness.json(put.body)! as Map).cast<String, Object?>();
    }
    final record = await tomSecretsSignStoreObject(
      device.key,
      TomSecretsStoreLabels.write,
      {
        'server': server,
        'client': client,
        'realm': realm,
        'vault': vault,
        'version': '$version',
        'previousBlob': previousBlob,
        'blob': blob,
        'size': bytes.length,
        'writer': device.name,
        'written': _time(),
      },
    );
    final r = await post(
      '/v1/store/ops',
      {'op': 'store.write', ...record}..remove('server'),
      session: session,
    );
    return (r.json! as Map).cast<String, Object?>();
  }

  Future<List<int>?> fetch(
    String session,
    String client,
    String realm,
    String blob,
  ) async {
    final r = await relay.send(
      'GET',
      '/v1/store/blobs/$client/$realm/$blob',
      headers: {'authorization': 'Tsm $session'},
    );
    return r.status == 200 ? r.body : null;
  }

  setUp(() async {
    github = FakeGitHubServer()
      ..commitFiles('acme-demo/vaults', {'README.md': 'x'});
    relay = await RelayHarness.start(
      _relay,
      github: (token) => GitHubApiClient(
        token: token,
        httpClient: github.client,
        baseUrl: FakeGitHubServer.baseUrl,
        minMutativeInterval: Duration.zero,
      ),
      githubTokenCheck: tomSecretsGitHubTokenCheck(
        baseUrl: FakeGitHubServer.baseUrl,
        httpClient: github.client,
      ),
    );
    final identity =
        (RelayHarness.json((await relay.send('GET', '/v1/identity')).body)!
                as Map)
            .cast<String, Object?>();
    server = identity['fingerprint']! as String;
    owner = (await TomSecretsServerKeys.loadOwner(
      p.join(relay.storage.path, 'store', 'keys'),
    ))!;
    adminA = await _Device.make('mbp', 1);
    phoneA = await _Device.make('phone', 2);
    adminB = await _Device.make('bob-laptop', 3);
    stranger = await _Device.make('stranger', 4);
    expect(
      (await ownerRequest({
        'op': 'owner.client.create',
        'client': 'acme',
        'name': 'Acme Demo',
        'policy': {
          'maxRealms': 3,
          'storageKinds': ['local', 'github'],
          'keepVersions': 2,
        },
        'admin': {
          'device': adminA.name,
          'approverKey': adminA.key.publicKey.toJson(),
        },
      }))['op'],
      'owner.clientInfo',
    );
    await ownerRequest({
      'op': 'owner.client.create',
      'client': 'bravo',
      'name': 'Bravo Demo',
      'policy': {
        'maxRealms': 1,
        'storageKinds': ['local'],
      },
      'admin': {
        'device': adminB.name,
        'approverKey': adminB.key.publicKey.toJson(),
      },
    });
  });

  tearDown(() => relay.stop());

  test('the identity names its fingerprint and words', () async {
    final r = RelayHarness.json(
      (await relay.send('GET', '/v1/identity')).body,
    ) as Map;
    expect(r['fingerprint'], hasLength(64));
    expect('${r['words']}'.split('-'), hasLength(8));
    expect(r['identity'], isA<String>());
  });

  test(
    'two clients with every storage kind read and write only their own',
    () async {
      final mapped = await Directory(p.join(relay.storage.path, 'mapped'))
          .create();
      expect(
        (await ownerRequest({
          'op': 'owner.realm.map',
          'client': 'acme',
          'realm': 'legacy',
          'path': mapped.path,
        }))['op'],
        'ok',
      );
      for (final (realm, extra) in [
        ('main', <String, Object?>{'storage': 'local'}),
        (
          'web',
          <String, Object?>{
            'storage': 'github',
            'repository': 'acme-demo/vaults',
            'token': 'github_pat_demo',
          },
        ),
      ]) {
        final created = await adminRequest(adminA, 'acme', {
          'op': 'store.realm.create',
          'client': 'acme',
          'realm': realm,
          ...extra,
          'devices': await deviceList(
            adminA,
            'acme',
            realm,
            'primary.kdbx',
            1,
            [adminA.entry('write', role: 'approver'), phoneA.entry('write')],
          ),
        });
        expect(created['op'], 'store.realmList', reason: '$created');
      }
      await adminRequest(adminB, 'bravo', {
        'op': 'store.realm.create',
        'client': 'bravo',
        'realm': 'main',
        'storage': 'local',
      });

      // acme writes in each of its realms, the phone too.
      for (final realm in ['main', 'web', 'legacy']) {
        final s = (await open(adminA, 'acme', realm)).token!;
        final bytes = utf8.encode('acme $realm v1');
        final w = await write(
          adminA,
          s,
          'acme',
          realm,
          'primary.kdbx',
          1,
          bytes,
        );
        expect(w['op'], 'store.written', reason: '$realm: $w');
        final got = await fetch(s, 'acme', realm, tomSecretsBlobId(bytes));
        expect(got, bytes, reason: realm);
      }
      expect(
        github.fileAt('acme-demo/vaults', 'tsm/primary.kdbx'),
        'acme web v1',
      );
      expect(
        File(p.join(mapped.path, 'index', 'primary.kdbx.json')).existsSync(),
        isTrue,
      );
      final phone = (await open(phoneA, 'acme', 'main')).token!;
      final head = await post('/v1/store/ops', {
        'op': 'store.head',
        'client': 'acme',
        'realm': 'main',
      }, session: phone);
      expect(((head.json! as Map)['heads'] as List).single['version'], '1');

      // bravo writes its own realm; acme's session never reaches it.
      final b = (await open(adminB, 'bravo', 'main')).token!;
      expect(
        (await write(adminB, b, 'bravo', 'main', 'x.kdbx', 1, [1, 2, 3]))['op'],
        'store.written',
      );
      final acme = (await open(adminA, 'acme', 'main')).token!;
      final cross = await post('/v1/store/ops', {
        'op': 'store.head',
        'client': 'bravo',
        'realm': 'main',
      }, session: acme);
      final none = await post('/v1/store/ops', {
        'op': 'store.head',
        'client': 'nobody',
        'realm': 'main',
      }, session: acme);
      // Another client's realm and no realm answer the same.
      expect(cross.status, 404);
      expect(cross.json, none.json);
      expect(
        await fetch(acme, 'bravo', 'main', tomSecretsBlobId([1, 2, 3])),
        isNull,
      );
    },
  );

  test(
    'a device of client A is refused on client B\'s realm, even signed',
    () async {
      await adminRequest(adminB, 'bravo', {
        'op': 'store.realm.create',
        'client': 'bravo',
        'realm': 'main',
        'storage': 'local',
      });
      final r = await open(adminA, 'bravo', 'main');
      expect(r.token, isNull);
      expect((r.answer['details'] as Map)['reason'], 'not_listed');
      final other = await adminRequest(adminA, 'bravo', {
        'op': 'store.realms',
        'client': 'bravo',
      });
      expect((other['details'] as Map)['reason'], 'not_listed');
    },
  );

  test('a device listed with a slot key only gets its token sealed to that '
      'key, reads and cannot write; another slot key opens nothing', () async {
    final slot = await TomSecretsMemberKey.generate();
    final other = await TomSecretsMemberKey.generate();
    addTearDown(() {
      slot.dispose();
      other.dispose();
    });
    String idOf(List<int> key) => [
      for (final b in sha256.convert(key).bytes.sublist(0, 8))
        b.toRadixString(16).padLeft(2, '0'),
    ].join();
    final slotKey = slot.recipient.publicKey;
    final slotKeyId = idOf(slotKey);
    Map<String, Object?> slotEntry(String device, List<int> key, String id) => {
      'device': device,
      'role': 'server',
      // Listed to write: a slot-key session reads all the same.
      'access': 'write',
      'slotKey': base64.encode(key),
      'slotKeyId': id,
    };
    await adminRequest(adminA, 'acme', {
      'op': 'store.realm.create',
      'client': 'acme',
      'realm': 'main',
      'storage': 'local',
      'devices': await deviceList(adminA, 'acme', 'main', 'primary.kdbx', 1, [
        adminA.entry('write', role: 'approver'),
        slotEntry('srv1', slotKey, slotKeyId),
        // An entry whose id is not its key's names no key.
        slotEntry('srv2', other.recipient.publicKey, slotKeyId),
      ]),
    });
    final admin = (await open(adminA, 'acme', 'main')).token!;
    final bytes = utf8.encode('acme main v1');
    expect(
      (await write(
        adminA,
        admin,
        'acme',
        'main',
        'primary.kdbx',
        1,
        bytes,
      ))['op'],
      'store.written',
    );

    Future<({int status, Map<String, Object?> answer})> openSlot(
      String device,
      String id,
    ) async {
      final c = await relay.send(
        'GET',
        '/v1/store/challenge?clientNonce='
            '${base64Url.encode(List.filled(32, 9))}',
      );
      final challenge = (RelayHarness.json(c.body)! as Map)
          .cast<String, Object?>();
      final r = await post('/v1/store/session', {
        'op': 'store.auth',
        'client': 'acme',
        'realm': 'main',
        'device': device,
        'slotKeyId': id,
        'nonce': challenge['nonce'],
        'clientNonce': challenge['clientNonce'],
        'time': _time(),
      });
      return (
        status: r.status,
        answer: (r.json! as Map).cast<String, Object?>(),
      );
    }

    final opened = await openSlot('srv1', slotKeyId);
    expect(opened.status, 200, reason: '${opened.answer}');
    expect(opened.answer['op'], 'store.session');
    expect(opened.answer.containsKey('token'), isFalse);
    expect(opened.answer['access'], {
      'read': ['primary.kdbx'],
      'write': <String>[],
    });
    final sealed = base64.decode(opened.answer['sealedToken']! as String);
    // Only the slot key opens it.
    await expectLater(
      tomSecretsAgeDecrypt(sealed, [TomSecretsAgeHybridIdentity(other)]),
      throwsA(isA<TomSecretsAgeException>()),
    );
    final token = utf8.decode(
      await tomSecretsAgeDecrypt(sealed, [TomSecretsAgeHybridIdentity(slot)]),
    );

    // It reads the heads and the blob.
    final head = await post('/v1/store/ops', {
      'op': 'store.head',
      'client': 'acme',
      'realm': 'main',
    }, session: token);
    expect(head.status, 200, reason: '${head.json}');
    expect(((head.json! as Map)['heads'] as List).single['version'], '1');
    expect(await fetch(token, 'acme', 'main', tomSecretsBlobId(bytes)), bytes);

    // It uploads, writes and removes nothing.
    final upload = utf8.encode('acme main v2');
    final put = await relay.send(
      'PUT',
      '/v1/store/blobs/acme/main/${tomSecretsBlobId(upload)}',
      body: upload,
      headers: {'authorization': 'Tsm $token'},
    );
    expect(put.status, 403);
    expect(
      ((RelayHarness.json(put.body)! as Map)['details'] as Map)['reason'],
      'not_listed',
    );
    final removed = await post('/v1/store/ops', {
      'op': 'store.delete',
      'client': 'acme',
      'realm': 'main',
      'vault': 'primary.kdbx',
      'version': '2',
      'previousBlob': tomSecretsBlobId(bytes),
      'deleter': 'srv1',
      'deleted': _time(),
      'signatures': <String, Object?>{},
    }, session: token);
    expect(removed.status, 403);
    expect(((removed.json! as Map)['details'] as Map)['reason'], 'not_listed');

    // Another slot key, or a listed id under the wrong key, opens nothing.
    for (final (device, id) in [
      ('srv1', idOf(other.recipient.publicKey)),
      ('srv2', slotKeyId),
      ('srv9', slotKeyId),
    ]) {
      final refused = await openSlot(device, id);
      expect(refused.status, 403, reason: device);
      expect(refused.answer.containsKey('sealedToken'), isFalse);
      expect((refused.answer['details'] as Map)['reason'], 'not_listed');
    }

    // Taken off the list, its session ends at once.
    await post('/v1/store/ops', {
      'op': 'store.devices.set',
      'client': 'acme',
      'realm': 'main',
      'list': await deviceList(adminA, 'acme', 'main', 'primary.kdbx', 2, [
        adminA.entry('write', role: 'approver'),
      ]),
    }, session: admin);
    final after = await post('/v1/store/ops', {
      'op': 'store.head',
      'client': 'acme',
      'realm': 'main',
    }, session: token);
    expect(after.status, 403);
    expect(((after.json! as Map)['details'] as Map)['reason'], 'not_listed');
    // The owner counts the distinct devices the lists name now.
    final acme =
        ((await ownerRequest({'op': 'owner.clients'}))['clients']! as List)
            .cast<Map>()
            .singleWhere((c) => c['client'] == 'acme');
    expect(acme['usage'], containsPair('devices', 1));
  });

  test('unlisted, revoked and wrongly signing devices are refused', () async {
    await adminRequest(adminA, 'acme', {
      'op': 'store.realm.create',
      'client': 'acme',
      'realm': 'main',
      'storage': 'local',
      'devices': await deviceList(adminA, 'acme', 'main', 'primary.kdbx', 1, [
        adminA.entry('write', role: 'approver'),
        phoneA.entry('write'),
      ]),
    });
    final unlisted = await open(stranger, 'acme', 'main');
    expect((unlisted.answer['details'] as Map)['reason'], 'not_listed');
    final forged = await open(phoneA, 'acme', 'main', signWith: stranger.key);
    expect((forged.answer['details'] as Map)['reason'], 'bad_signature');

    final phone = (await open(phoneA, 'acme', 'main')).token!;
    // Revoked: a new list without the phone ends its session at once.
    final admin = (await open(adminA, 'acme', 'main')).token!;
    final set = await post('/v1/store/ops', {
      'op': 'store.devices.set',
      'client': 'acme',
      'realm': 'main',
      'list': await deviceList(adminA, 'acme', 'main', 'primary.kdbx', 2, [
        adminA.entry('write', role: 'approver'),
      ]),
    }, session: admin);
    expect((set.json! as Map)['op'], 'store.deviceLists');
    final after = await post('/v1/store/ops', {
      'op': 'store.head',
      'client': 'acme',
      'realm': 'main',
    }, session: phone);
    expect(after.status, 403);
    expect(((after.json! as Map)['details'] as Map)['reason'], 'not_listed');
    // A list signed by someone who is no admin is refused.
    final bad = await post('/v1/store/ops', {
      'op': 'store.devices.set',
      'client': 'acme',
      'realm': 'main',
      'list': await deviceList(phoneA, 'acme', 'main', 'primary.kdbx', 3, [
        phoneA.entry('write', role: 'approver'),
      ]),
    }, session: admin);
    expect(((bad.json! as Map)['details'] as Map)['reason'], 'bad_signature');
  });

  test(
    'older versions, non-fast-forwards and replayed challenges are refused',
    () async {
      await adminRequest(adminA, 'acme', {
        'op': 'store.realm.create',
        'client': 'acme',
        'realm': 'main',
        'storage': 'local',
      });
      final s = (await open(adminA, 'acme', 'main')).token!;
      final v1 = utf8.encode('v1');
      expect(
        (await write(adminA, s, 'acme', 'main', 'p.kdbx', 5, v1))['op'],
        'store.written',
      );
      final older = await write(
        adminA,
        s,
        'acme',
        'main',
        'p.kdbx',
        5,
        utf8.encode('v2'),
        previousBlob: tomSecretsBlobId(v1),
      );
      expect((older['details'] as Map)['reason'], 'rolled_back');
      final stale = await write(
        adminA,
        s,
        'acme',
        'main',
        'p.kdbx',
        6,
        utf8.encode('v3'),
        previousBlob: tomSecretsBlobId(utf8.encode('other')),
      );
      expect((stale['details'] as Map)['reason'], 'stale_base');
      final replay = await open(adminA, 'acme', 'main', replay: true);
      expect((replay.answer['details'] as Map)['reason'], 'nonce');
    },
  );

  test('the policy\'s realm count and storage kinds are enforced', () async {
    // The realm list carries the policy, so a device shows its limits.
    final before = await adminRequest(adminB, 'bravo', {
      'op': 'store.realms',
      'client': 'bravo',
    });
    expect(before['realms'], isEmpty);
    expect(before['policy'], containsPair('maxRealms', 1));
    expect((before['policy']! as Map)['storageKinds'], ['local']);
    final github = await adminRequest(adminB, 'bravo', {
      'op': 'store.realm.create',
      'client': 'bravo',
      'realm': 'web',
      'storage': 'github',
      'repository': 'acme-demo/vaults',
      'token': 'github_pat_demo',
    });
    expect((github['details'] as Map)['reason'], 'policy');
    await adminRequest(adminB, 'bravo', {
      'op': 'store.realm.create',
      'client': 'bravo',
      'realm': 'main',
      'storage': 'local',
    });
    final second = await adminRequest(adminB, 'bravo', {
      'op': 'store.realm.create',
      'client': 'bravo',
      'realm': 'more',
      'storage': 'local',
    });
    expect((second['details'] as Map)['reason'], 'policy');
    // The owner's usage: the realm, never its content.
    final bravo =
        ((await ownerRequest({'op': 'owner.clients'}))['clients']! as List)
            .cast<Map>()
            .singleWhere((c) => c['client'] == 'bravo');
    expect(bravo['usage'], containsPair('realms', 1));
    expect(bravo['usage'], contains('devices'));
    final path = await adminRequest(adminB, 'bravo', {
      'op': 'store.realm.create',
      'client': 'bravo',
      'realm': 'mine',
      'storage': 'path',
    });
    expect((path['details'] as Map)['reason'], 'storage');
  });

  test('a suspended client is refused', () async {
    await adminRequest(adminA, 'acme', {
      'op': 'store.realm.create',
      'client': 'acme',
      'realm': 'main',
      'storage': 'local',
    });
    final s = (await open(adminA, 'acme', 'main')).token!;
    await ownerRequest({
      'op': 'owner.client.suspend',
      'client': 'acme',
      'suspended': true,
    });
    final head = await post('/v1/store/ops', {
      'op': 'store.head',
      'client': 'acme',
      'realm': 'main',
    }, session: s);
    expect(head.status, 403);
    final again = await open(adminA, 'acme', 'main');
    expect((again.answer['details'] as Map)['reason'], 'suspended');
  });

  test('owner requests without the owner key are refused', () async {
    final other = (await TomSecretsServerKeys.load(
      p.join(relay.storage.path, 'other-keys'),
    )).owner;
    final r = await ownerRequest({'op': 'owner.clients'}, key: other);
    expect((r['details'] as Map)['reason'], 'bad_signature');
    final ok = await ownerRequest({'op': 'owner.clients'});
    expect(ok['op'], 'owner.clientList');
    expect(
      (ok['clients'] as List).map((c) => (c as Map)['client']),
      unorderedEquals(['acme', 'bravo']),
    );
  });

  test('versions beyond keepVersions are purged', () async {
    await adminRequest(adminA, 'acme', {
      'op': 'store.realm.create',
      'client': 'acme',
      'realm': 'main',
      'storage': 'local',
    });
    final s = (await open(adminA, 'acme', 'main')).token!;
    var previous = '';
    final blobs = <String>[];
    for (var v = 1; v <= 4; v++) {
      final bytes = utf8.encode('version $v');
      final w = await write(
        adminA,
        s,
        'acme',
        'main',
        'p.kdbx',
        v,
        bytes,
        previousBlob: previous,
      );
      expect(w['op'], 'store.written');
      previous = tomSecretsBlobId(bytes);
      blobs.add(previous);
    }
    final history = await post('/v1/store/ops', {
      'op': 'store.history',
      'client': 'acme',
      'realm': 'main',
      'vault': 'p.kdbx',
    }, session: s);
    expect(
      ((history.json! as Map)['versions'] as List).map(
        (v) => (v as Map)['version'],
      ),
      ['4', '3'],
    );
    expect(await fetch(s, 'acme', 'main', blobs[0]), isNull);
    expect(await fetch(s, 'acme', 'main', blobs[3]), isNotNull);
  });

  test('traversal, other ids and enumeration are refused', () async {
    await adminRequest(adminA, 'acme', {
      'op': 'store.realm.create',
      'client': 'acme',
      'realm': 'main',
      'storage': 'local',
    });
    final traversal = await adminRequest(adminA, 'acme', {
      'op': 'store.realm.create',
      'client': 'acme',
      'realm': '../bravo',
      'storage': 'local',
    });
    expect((traversal['details'] as Map)['reason'], 'realm');
    final s = (await open(adminA, 'acme', 'main')).token!;
    final vault = await write(
      adminA,
      s,
      'acme',
      'main',
      '../../tenancy.json',
      1,
      [1],
    );
    expect((vault['details'] as Map)['reason'], 'vault');
    final blob = await relay.send(
      'PUT',
      '/v1/store/blobs/acme/main/..%2F..%2Fkeys',
      body: [1],
      headers: {'authorization': 'Tsm $s'},
    );
    expect(blob.status, isNot(200));
    // An owner request reaches nothing of a client through a path.
    final map = await ownerRequest({
      'op': 'owner.realm.map',
      'client': 'acme',
      'realm': 'rel',
      'path': 'relative/dir',
    });
    expect((map['details'] as Map)['reason'], 'path');
    // A client admin lists its own realms only.
    final list = await adminRequest(adminA, 'acme', {
      'op': 'store.realms',
      'client': 'acme',
    });
    expect((list['realms'] as List).map((r) => (r as Map)['realm']), ['main']);
    expect(
      File(p.join(relay.storage.path, 'store', 'keys', 'owner-key.json'))
          .existsSync(),
      isTrue,
    );
  });

  test('the owner\'s command line signs on this host and reports', () async {
    final configuration = TomSecretsRelayServerConfiguration(['port=0'])
      ..port = relay.port
      ..host = '127.0.0.1'
      ..relaySettings = _relay.withStorage(relay.storage.path)
      ..database = relay.app.state.store!.config.database;
    final out = StringBuffer();
    final err = StringBuffer();
    expect(
      await tomSecretsOwnerCommand(
        ['owner', 'show'],
        configuration,
        out: out,
        err: err,
      ),
      0,
    );
    expect('$out', contains(server));
    out.clear();
    expect(
      await tomSecretsOwnerCommand(
        ['clients', 'create', 'carol', 'name=Carol', 'maxRealms=2'],
        configuration,
        out: out,
        err: err,
      ),
      0,
      reason: '$err$out',
    );
    out.clear();
    expect(
      await tomSecretsOwnerCommand(
        ['clients', 'list'],
        configuration,
        out: out,
        err: err,
      ),
      0,
    );
    expect('$out', contains('carol'));
    expect(
      await tomSecretsOwnerCommand(
        ['clients', 'suspend', 'carol'],
        configuration,
        out: out,
        err: err,
      ),
      0,
    );
    expect(
      await tomSecretsOwnerCommand(
        ['invitations', 'create', 'carol'],
        configuration,
        out: out,
        err: err,
      ),
      isNot(0),
    );
    expect(
      await tomSecretsStoreHealthLine(
        tomSecretsStoreDirectoryOf(configuration),
        database: configuration.database,
      ),
      'store: 3 clients, 0 realms, last backup none',
    );
  });
}

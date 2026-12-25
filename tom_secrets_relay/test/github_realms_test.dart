// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** GitHub realms on a server (protocol.md 6.20) over loopback,
/// against the fake GitHub server: a realm created with a checked token,
/// an existing direct-access realm adopted without copying, a device
/// writing the repository directly beside writes through the server
/// (parallel access: the version and non-fast-forward rules, outside
/// writes), server-only mode with its `outside_write` alert, migration
/// between `github` and `local` with what it leaves behind, and the
/// conditional watch of a repository's head; the token check's answer per
/// step GitHub answers. Demo data only.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_github_api/tom_github_api.dart';
import 'package:tom_secrets_age/tom_secrets_age.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'push_support.dart';
import 'relay_harness.dart';

const _relay = TomSecretsRelayConfig(
  mode: TomSecretsRelayMode.open,
  requestsPerSecond: 1000,
  requestsPerMinute: 100000,
  requestsPerDay: 1000000,
);

/// The direct-access realm's repository and the one a migration goes to.
const _repo = 'acme-demo/vaults';
const _other = 'acme-demo/server-vaults';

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
  group('the token check', () {
    /// A GitHub answering [status] for the step `METHOD path-end` (a pattern) and
    /// every other step as GitHub does; the requests it saw in [seen].
    http.Client github(Map<String, int> status, List<String> seen) =>
        MockClient((r) async {
          final step = '${r.method} ${r.url.path}';
          seen.add(step);
          for (final MapEntry(:key, :value) in status.entries) {
            if (step.startsWith(key.split(' ').first) &&
                RegExp('${key.split(' ').last}\$').hasMatch(r.url.path)) {
              return http.Response('{"message":"demo"}', value);
            }
          }
          return switch (r.method) {
            'GET' when r.url.path.endsWith('/heads/main') => http.Response(
              jsonEncode({
                'ref': 'refs/heads/main',
                'object': {'sha': 'a' * 40},
              }),
              200,
            ),
            'GET' => http.Response(jsonEncode({'default_branch': 'main'}), 200),
            'POST' => http.Response('{}', 201),
            _ => http.Response('', 204),
          };
        });

    Future<String?> answer(Map<String, int> status, [List<String>? seen]) =>
        tomSecretsGitHubTokenCheck(
          baseUrl: 'https://github.test',
          httpClient: github(status, seen ?? []),
          // One attempt: a step's answer decides, not the retries' waits.
          retryPolicy: const GitHubRetryPolicy(maxAttempts: 1),
        )('demo-token', 'acme-demo/vaults');

    test('each step GitHub answers decides as before', () async {
      final seen = <String>[];
      expect(await answer({}, seen), isNull);
      expect(seen, [
        'GET /repos/acme-demo/vaults',
        'GET /repos/acme-demo/vaults/git/ref/heads/main',
        'POST /repos/acme-demo/vaults/git/refs',
        startsWith(
          'DELETE /repos/acme-demo/vaults/git/refs/heads/'
          'tsm-token-check-',
        ),
      ]);
      expect(await answer({'GET /acme-demo/vaults': 401}), 'token_refused');
      expect(await answer({'GET /acme-demo/vaults': 404}), 'token_no_access');
      expect(await answer({'GET /acme-demo/vaults': 500}), 'token_no_access');
      expect(await answer({'GET /heads/main': 500}), 'token_no_access');
      expect(await answer({'POST /git/refs': 403}), 'token_read_only');
      expect(await answer({'POST /git/refs': 401}), 'token_read_only');
      expect(await answer({'POST /git/refs': 500}), 'token_read_only');
      expect(
        await answer({'DELETE /heads/tsm-token-check-[0-9a-f]{12}': 500}),
        isNull,
        reason: 'it could write',
      );
    });

    test(
      'a GitHub that cannot be reached: the failure as it was raised',
      () async {
        await expectLater(
          tomSecretsGitHubTokenCheck(
            baseUrl: 'https://github.test',
            httpClient: MockClient(
              (_) async => throw http.ClientException('demo down'),
            ),
          )('demo-token', 'acme-demo/vaults'),
          throwsA(
            isA<http.ClientException>().having(
              (e) => e.message,
              'message',
              'demo down',
            ),
          ),
        );
      },
    );
  });

  late RelayHarness relay;
  late FakeGitHubServer github;
  late String server;
  late TomSecretsCompositeKey owner;
  late _Device admin, phone;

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

  Future<Map<String, Object?>> adminRequest(Map<String, Object?> body) async {
    final env = <String, Object?>{
      'client': 'acme',
      'device': admin.name,
      'keyId': admin.key.keyId,
      'body': jsonEncode({'client': 'acme', ...body}),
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

  Future<Map<String, Object?>> deviceList(String realm, String vault) =>
      tomSecretsSignStoreObject(admin.key, TomSecretsStoreLabels.devices, {
        'server': server,
        'client': 'acme',
        'realm': realm,
        'vault': vault,
        'version': '1',
        'devices': [
          admin.entry('write', role: 'approver'),
          phone.entry('write'),
        ],
        'admin': admin.name,
        'issued': _time(),
      });

  Future<String> session(_Device device, String realm) async {
    final c = await relay.send(
      'GET',
      '/v1/store/challenge?clientNonce=${base64Url.encode(List.filled(32, 7))}',
    );
    final challenge = (RelayHarness.json(c.body)! as Map)
        .cast<String, Object?>();
    final signed = await tomSecretsSignStoreObject(
      device.key,
      TomSecretsStoreLabels.auth,
      {
        'client': 'acme',
        'realm': realm,
        'device': device.name,
        'keyId': device.key.keyId,
        'nonce': challenge['nonce'],
        'clientNonce': challenge['clientNonce'],
        'time': _time(),
        'server': server,
      },
    );
    final r = await post(
      '/v1/store/session',
      {'op': 'store.auth', ...signed}..remove('server'),
    );
    return (r.json! as Map)['token']! as String;
  }

  Future<Map<String, Object?>> heads(String s, String realm) async =>
      ((await post('/v1/store/ops', {
                'op': 'store.head',
                'client': 'acme',
                'realm': realm,
              }, session: s)).json!
              as Map)
          .cast<String, Object?>();

  Map<String, Object?> headOf(Map<String, Object?> answer, String vault) =>
      ((answer['heads']! as List).cast<Map>().firstWhere(
        (h) => h['vault'] == vault,
      )).cast<String, Object?>();

  Future<Map<String, Object?>> write(
    _Device device,
    String s,
    String realm,
    String vault,
    int version,
    List<int> bytes, {
    required String previousBlob,
  }) async {
    final blob = tomSecretsBlobId(bytes);
    await relay.send(
      'PUT',
      '/v1/store/blobs/acme/$realm/$blob',
      body: bytes,
      headers: {'authorization': 'Tsm $s'},
    );
    final record = await tomSecretsSignStoreObject(
      device.key,
      TomSecretsStoreLabels.write,
      {
        'server': server,
        'client': 'acme',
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
      session: s,
    );
    return (r.json! as Map).cast<String, Object?>();
  }

  Future<List<int>?> fetch(String s, String realm, String blob) async {
    final r = await relay.send(
      'GET',
      '/v1/store/blobs/acme/$realm/$blob',
      headers: {'authorization': 'Tsm $s'},
    );
    return r.status == 200 ? r.body : null;
  }

  /// A device of the direct-access realm committing to the repository.
  void direct(String path, String text) => github.commitBytes(_repo, {
    path: Uint8List.fromList(utf8.encode(text)),
  }, message: 'a direct save');

  Future<Map<String, Object?>> adopt() async => adminRequest({
    'op': 'store.realm.adopt',
    'realm': 'home',
    'repository': _repo,
    'token': 'github_pat_demo',
    'devices': [
      await deviceList('home', 'primary.kdbx.tsmx'),
      await deviceList('home', 'team/web.kdbx'),
    ],
  });

  setUp(() async {
    github = FakeGitHubServer();
    // The direct-access realm: three saves of the primary, one of a vault.
    for (final v in ['v1', 'v2', 'v3']) {
      direct('primary.kdbx.tsmx', 'primary $v');
    }
    direct('team/web.kdbx', 'web v1');
    github.commitFiles(_other, {'README.md': 'empty'});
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
    server =
        ((RelayHarness.json((await relay.send('GET', '/v1/identity')).body)!
                as Map)['fingerprint'])!
            as String;
    owner = (await TomSecretsServerKeys.loadOwner(
      p.join(relay.storage.path, 'store', 'keys'),
    ))!;
    admin = await _Device.make('mbp', 1);
    phone = await _Device.make('phone', 2);
    final env = await TomSecretsStoreService.signOwnerRequest(owner, server, {
      'op': 'owner.client.create',
      'client': 'acme',
      'name': 'Acme Demo',
      'policy': {
        'maxRealms': 3,
        'storageKinds': ['local', 'github'],
        'keepVersions': 3,
      },
      'admin': {
        'device': admin.name,
        'approverKey': admin.key.publicKey.toJson(),
      },
    });
    expect((await post('/v1/owner', env)).status, 200);
  });

  tearDown(() => relay.stop());

  test('a GitHub realm is created with a checked token; a token for the '
      'wrong repository is refused, at a creation and an adoption', () async {
    final created = await adminRequest({
      'op': 'store.realm.create',
      'realm': 'web',
      'storage': 'github',
      'repository': _other,
      'token': 'github_pat_demo',
      'devices': await deviceList('web', 'primary.kdbx'),
    });
    expect(created['op'], 'store.realmList', reason: '$created');
    final realm = (created['realms']! as List).cast<Map>().single;
    expect(realm['storage'], 'github');
    expect(realm['parallel'], isTrue);
    final s = await session(admin, 'web');
    final w = await write(
      admin,
      s,
      'web',
      'primary.kdbx',
      1,
      utf8.encode('first primary'),
      previousBlob: '',
    );
    expect(w['op'], 'store.written', reason: '$w');
    expect(github.fileAt(_other, 'tsm/primary.kdbx'), 'first primary');

    for (final op in ['store.realm.create', 'store.realm.adopt']) {
      final refused = await adminRequest({
        'op': op,
        'realm': 'wrong',
        'storage': 'github',
        'repository': 'acme-demo/not-the-one',
        'token': 'github_pat_demo',
      });
      expect(refused['kind'], 'malformed', reason: '$op: $refused');
      expect((refused['details'] as Map)['reason'], 'token');
      expect((refused['details'] as Map)['problem'], 'token_no_access');
    }
  });

  test('an existing direct-access realm is adopted and served through the '
      'server without copying anything: its history stays', () async {
    final before = github.repo(_repo).refs['heads/main'];
    final adopted = await adopt();
    expect(adopted['op'], 'store.realmList', reason: '$adopted');

    final realm = (adopted['realms']! as List).cast<Map>().single;
    expect(realm['adopted'], isA<String>());
    expect(realm['mode'], 'direct');
    expect(realm['parallel'], isTrue);
    expect(
      {for (final h in (adopted['heads']! as List).cast<Map>()) h['vault']},
      {'primary.kdbx.tsmx', 'team/web.kdbx'},
    );
    // Nothing written: the branch is where the devices left it.
    expect(github.repo(_repo).refs['heads/main'], before);

    final s = await session(phone, 'home');
    final answer = await heads(s, 'home');
    expect(answer['parallel'], isTrue);
    final head = headOf(answer, 'primary.kdbx.tsmx');
    expect(head['outside'], isTrue);
    expect(
      await fetch(s, 'home', '${head['blob']}'),
      utf8.encode('primary v3'),
    );
  });

  test('parallel access: a direct writer and writes through the server '
      'stay consistent by the previous blob and the version', () async {
    await adopt();
    final s = await session(phone, 'home');
    var head = headOf(await heads(s, 'home'), 'primary.kdbx.tsmx');
    // Through the server on top of the direct head.
    var w = await write(
      phone,
      s,
      'home',
      'primary.kdbx.tsmx',
      4,
      utf8.encode('primary v4 by the phone'),
      previousBlob: '${head['blob']}',
    );
    expect(w['op'], 'store.written', reason: '$w');
    expect(
      github.fileAt(_repo, 'primary.kdbx.tsmx'),
      'primary v4 by the phone',
    );
    expect(
      github.fileAt(_repo, '.tsm/store/primary.kdbx.tsmx.json'),
      contains('"version":"4"'),
    );
    // A device writing directly meanwhile.
    final through = tomSecretsBlobId(utf8.encode('primary v4 by the phone'));
    direct('primary.kdbx.tsmx', 'primary v5 direct');
    // The phone's next write on the old head is a non-fast-forward.
    w = await write(
      phone,
      s,
      'home',
      'primary.kdbx.tsmx',
      5,
      utf8.encode('primary v5 by the phone'),
      previousBlob: through,
    );
    expect((w['details'] as Map)['reason'], 'stale_base');
    // It fetches the outside head, merges and writes on top of it.
    head = headOf(await heads(s, 'home'), 'primary.kdbx.tsmx');
    expect(head['outside'], isTrue);
    expect(
      await fetch(s, 'home', '${head['blob']}'),
      utf8.encode('primary v5 direct'),
    );
    w = await write(
      phone,
      s,
      'home',
      'primary.kdbx.tsmx',
      6,
      utf8.encode('primary v6 merged'),
      previousBlob: '${head['blob']}',
    );
    expect(w['op'], 'store.written', reason: '$w');
    // A version not above the server's own head is refused.
    w = await write(
      phone,
      s,
      'home',
      'primary.kdbx.tsmx',
      6,
      utf8.encode('primary v6 again'),
      previousBlob: tomSecretsBlobId(utf8.encode('primary v6 merged')),
    );
    expect((w['details'] as Map)['reason'], 'rolled_back');
    expect(github.fileAt(_repo, 'primary.kdbx.tsmx'), 'primary v6 merged');
  });

  test('server only: switched devices are refused nothing, the mode is '
      'recorded, and a commit the server did not make is marked '
      'outside_write', () async {
    await adopt();
    final on = await adminRequest({
      'op': 'store.realm.serverOnly',
      'realm': 'home',
      'on': true,
    });
    final realm = (on['realms']! as List).cast<Map>().single;
    expect(realm['mode'], 'serverOnly');
    expect(realm.containsKey('parallel'), isFalse);
    final s = await session(phone, 'home');
    final answer = await heads(s, 'home');
    expect(answer['mode'], 'serverOnly');
    expect(answer.containsKey('parallel'), isFalse);
    var head = headOf(answer, 'team/web.kdbx');
    final w = await write(
      phone,
      s,
      'home',
      'team/web.kdbx',
      2,
      utf8.encode('web v2'),
      previousBlob: '${head['blob']}',
    );
    expect(w['op'], 'store.written', reason: '$w');
    head = headOf(await heads(s, 'home'), 'team/web.kdbx');
    expect(head.containsKey('alert'), isFalse);
    // The primary's last direct save, from before server-only, is no alert.
    final primary = headOf(await heads(s, 'home'), 'primary.kdbx.tsmx');
    expect(primary['outside'], isTrue);
    expect(primary.containsKey('alert'), isFalse);

    // A token the devices did not revoke yet writes directly.
    direct('team/web.kdbx', 'web v3 outside');
    head = headOf(await heads(s, 'home'), 'team/web.kdbx');
    expect(head['outside'], isTrue);
    expect(head['alert'], 'outside_write');
    final listed = await adminRequest({'op': 'store.realms'});
    final writes =
        ((listed['realms']! as List).cast<Map>().single['outsideWrites']!
                as List)
            .cast<Map>();
    expect(writes.single['vault'], 'team/web.kdbx');
    // The record is in the database, as a restart reads it.
    final rows = await relay.app.state.store!.tenancy.database.read();
    expect(
      TomSecretsRealmRecord.fromJson(rows.realms['acme/home']!).mode,
      TomSecretsRealmMode.serverOnly,
    );
  });

  test('migration github -> local -> github keeps the newest content and '
      'states what is left behind', () async {
    await adopt();
    final s = await session(admin, 'home');
    final head = headOf(await heads(s, 'home'), 'primary.kdbx.tsmx');
    await write(
      admin,
      s,
      'home',
      'primary.kdbx.tsmx',
      4,
      utf8.encode('primary v4'),
      previousBlob: '${head['blob']}',
    );
    final repoHead = github.repo(_repo).refs['heads/main'];

    final dry = await adminRequest({
      'op': 'store.realm.migrate',
      'realm': 'home',
      'storage': 'local',
      'dryRun': true,
    });
    expect(dry['op'], 'store.migration', reason: '$dry');
    expect(dry['vaults'], 2);
    // Every commit of the branch: four direct saves, and the server's
    // write, which at the root of an adopted repository is two (the vault
    // file, then its write records).
    expect((dry['loss'] as Map)['storage'], 'github');
    expect((dry['loss'] as Map)['commits'], 6);
    expect(github.repo(_repo).refs['heads/main'], repoHead, reason: 'dry');

    final toLocal = await adminRequest({
      'op': 'store.realm.migrate',
      'realm': 'home',
      'storage': 'local',
    });
    expect(toLocal['op'], 'store.migration', reason: '$toLocal');
    final realm = (toLocal['realms']! as List).cast<Map>().single;
    expect(realm['storage'], 'local');
    expect(realm['mode'], 'direct');
    // The repository is left as it was.
    expect(github.repo(_repo).refs['heads/main'], repoHead);
    expect(github.fileAt(_repo, 'primary.kdbx.tsmx'), 'primary v4');

    var local = await session(admin, 'home');
    var h = headOf(await heads(local, 'home'), 'primary.kdbx.tsmx');
    expect(h['version'], '4');
    expect(
      await fetch(local, 'home', '${h['blob']}'),
      utf8.encode('primary v4'),
    );
    final web = headOf(await heads(local, 'home'), 'team/web.kdbx');
    expect(web['outside'], isTrue, reason: 'copied flagged as it was');
    // A write in the local realm, then back to GitHub.
    await write(
      admin,
      local,
      'home',
      'primary.kdbx.tsmx',
      5,
      utf8.encode('primary v5 local'),
      previousBlob: '${h['blob']}',
    );
    final back = await adminRequest({
      'op': 'store.realm.migrate',
      'realm': 'home',
      'storage': 'github',
      'repository': _other,
      'token': 'github_pat_demo',
      'dryRun': true,
    });
    expect((back['loss'] as Map)['storage'], 'local');
    expect((back['loss'] as Map)['versions'], 1);
    final toGitHub = await adminRequest({
      'op': 'store.realm.migrate',
      'realm': 'home',
      'storage': 'github',
      'repository': _other,
      'token': 'github_pat_demo',
    });
    expect(
      (toGitHub['realms']! as List).cast<Map>().single['storage'],
      'github',
      reason: '$toGitHub',
    );
    expect(github.fileAt(_other, 'tsm/primary.kdbx.tsmx'), 'primary v5 local');
    expect(github.fileAt(_other, 'tsm/team/web.kdbx'), 'web v1');
    local = await session(admin, 'home');
    h = headOf(await heads(local, 'home'), 'primary.kdbx.tsmx');
    expect(h['version'], '5');
    // The local directory was set aside, not deleted.
    expect(
      Directory(
        p.join(relay.storage.path, 'store', 'removed', 'acme'),
      ).listSync().single.path,
      contains('home-'),
    );
  });

  test('writes are refused while a realm migrates', () async {
    final store = relay.app.state.store!;
    await adopt();
    final realm = store.tenancy.realm('acme', 'home')!;
    await store.tenancy.change(
      () => realm.mode = TomSecretsRealmMode.migrating,
    );
    final s = await session(phone, 'home');
    final head = headOf(await heads(s, 'home'), 'team/web.kdbx');
    final w = await write(
      phone,
      s,
      'home',
      'team/web.kdbx',
      2,
      utf8.encode('web v2'),
      previousBlob: '${head['blob']}',
    );
    expect(w['kind'], 'unavailable');
    expect((w['details'] as Map)['reason'], 'migrating');
  });

  test('the watch of a repository asks conditionally and reports a head '
      'the server did not make', () async {
    final store = relay.app.state.store!;
    await adopt();
    final moved = <String>[];
    final stop = store.watchRealmHeads('acme', 'home', moved.add);
    await store.pollWatchedHeads();
    expect(moved, isEmpty, reason: 'the first poll learns the head');
    final quiet = github.notModifiedCount;
    await store.pollWatchedHeads();
    expect(github.notModifiedCount, quiet + 1, reason: 'a 304');
    expect(moved, isEmpty);
    direct('primary.kdbx.tsmx', 'primary v4 direct');
    await store.pollWatchedHeads();
    expect(moved, [github.repo(_repo).refs['heads/main']]);
    stop();
    direct('primary.kdbx.tsmx', 'primary v5 direct');
    await store.pollWatchedHeads();
    expect(moved, hasLength(1), reason: 'no watcher, no poll');
  });

  test('a direct commit to an adopted repository reaches a subscribed '
      'device by push; in server-only mode it also raises outside_write on '
      'the client admin\'s device', () async {
    final store = relay.app.state.store!;
    await adopt();
    final phonePush = await PushClient.connect(
      relay.ws('/v1/store/subscribe'),
      await session(phone, 'home'),
    );
    addTearDown(phonePush.close);
    await phonePush.next((e) => e['op'] == 'store.subscribed');
    await store.pollWatchedHeads();
    direct('team/web.kdbx', 'web v2 direct');
    await store.pollWatchedHeads();
    final pushed = await phonePush.next((e) => e['kind'] == 'head');
    final head = (pushed['head']! as Map).cast<String, Object?>();
    expect(head['vault'], 'team/web.kdbx');
    expect(head['outside'], isTrue);
    expect(head.containsKey('alert'), isFalse, reason: 'parallel access');

    await adminRequest({
      'op': 'store.realm.serverOnly',
      'realm': 'home',
      'on': true,
    });
    final adminPush = await PushClient.connect(
      relay.ws('/v1/store/subscribe'),
      await session(admin, 'home'),
    );
    addTearDown(adminPush.close);
    await adminPush.next((e) => e['op'] == 'store.subscribed');
    final from = phonePush.events.length;
    direct('team/web.kdbx', 'web v3 outside');
    await store.pollWatchedHeads();
    final alert = await adminPush.next((e) => e['kind'] == 'alert');
    expect(alert['alert'], 'outside_write');
    expect(alert['vault'], 'team/web.kdbx');
    final marked = await phonePush.next((e) => e['kind'] == 'head', from: from);
    expect((marked['head']! as Map)['alert'], 'outside_write');
    expect(
      await phonePush.arrives((e) => e['kind'] == 'alert', from: from),
      isFalse,
      reason: 'alerts go to the client admins',
    );
    // The client admin's audit says so too.
    await adminPush.next(
      (e) =>
          e['kind'] == 'audit' &&
          (e['records']! as List).cast<Map>().any(
            (r) => r['event'] == 'outside_write',
          ),
    );
  });
}

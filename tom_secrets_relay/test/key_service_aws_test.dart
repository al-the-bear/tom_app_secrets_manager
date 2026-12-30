// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The tenant key service's AWS identity (protocol.md 6.33)
/// against a fake STS on the loopback address (`store.awsStsEndpoints`): a
/// proof made with `TomAwsIdentityProof` for the server's identity
/// fingerprint wraps with the key the trusted role is granted; another
/// role, another account and a proof for another server are refused; a
/// proof presented twice is refused (the replay guard) without reaching
/// STS again; STS that cannot be reached answers `unavailable`. Demo data
/// only: the fake answers the role named by the access key id
/// (`AKIADEMO<ROLE>`), its account by the secret's first word.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart'
    show TomAwsCredentials, TomAwsIdentityProof;
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';
import 'store_harness.dart';

const _relay = TomSecretsRelayConfig(
  mode: TomSecretsRelayMode.open,
  requestsPerSecond: 1000,
  requestsPerMinute: 100000,
  requestsPerDay: 1000000,
);

const _key = 'main/uam/tenant-key';
const _account = '123456789012';

/// STS answering `GetCallerIdentity` with the assumed role its access key
/// id names (`AKIADEMOUAM` → role `uam`), in the account the session token
/// names (default [_account]); every call counted.
final class _FakeSts {
  _FakeSts._(this._server);

  static Future<_FakeSts> start() async =>
      _FakeSts._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0))
        .._serve();

  final HttpServer _server;
  int calls = 0;

  Uri get endpoint => Uri.parse('http://127.0.0.1:${_server.port}/');

  void _serve() => _server.listen((r) async {
    calls++;
    final body = await utf8.decoder.bind(r).join();
    final auth = r.headers.value('authorization') ?? '';
    final role = RegExp(
      r'Credential=AKIADEMO([A-Z]+)/',
    ).firstMatch(auth)?.group(1)?.toLowerCase();
    final account = r.headers.value('x-amz-security-token') ?? _account;
    if (body != TomAwsIdentityProof.body || role == null) {
      r.response
        ..statusCode = 403
        ..write(
          '<ErrorResponse><Error><Code>InvalidClientTokenId</Code>'
          '<Message>demo</Message></Error></ErrorResponse>',
        );
    } else {
      r.response.write(
        '<GetCallerIdentityResponse><GetCallerIdentityResult>'
        '<Arn>arn:aws:sts::$account:assumed-role/$role/i-0demo</Arn>'
        '<UserId>AROADEMO:i-0demo</UserId><Account>$account</Account>'
        '</GetCallerIdentityResult></GetCallerIdentityResponse>',
      );
    }
    await r.response.close();
  });

  Future<void> close() => _server.close(force: true);
}

void main() {
  late _FakeSts sts;
  late RelayHarness relay;
  late StoreHarness store;
  late StoreDevice admin;

  var started = DateTime.now().toUtc();
  setUp(() async {
    started = DateTime.now().toUtc();
    sts = await _FakeSts.start();
    relay = await RelayHarness.start(
      _relay,
      store: TomSecretsStoreConfig(
        enabled: true,
        awsStsEndpoints: {sts.endpoint},
      ),
    );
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
    for (final body in [
      {
        'op': 'key.trust.set',
        'trust': {
          'id': 'uam-aws',
          'kind': 'aws',
          'account': _account,
          'role': 'arn:aws:iam::$_account:role/uam',
        },
      },
      {'op': 'key.create', 'key': _key},
      {
        'op': 'key.grant.set',
        'key': _key,
        'principal': 'uam-aws',
        'ops': ['encrypt', 'read'],
      },
    ]) {
      final a = await store.adminRequest(admin, 'acme', body);
      expect(a['op'], 'key.done', reason: '$a');
    }
  });

  tearDown(() async {
    await relay.stop();
    await sts.close();
  });

  /// A proof signed as [role] in [account] for [serverId] (default the
  /// server's identity fingerprint), sent to the fake STS. Every proof is
  /// signed at the test's start ([started]): its signed nonce
  /// (`x-tom-nonce`) tells two proofs of the same second apart.
  String proof({String role = 'UAM', String? account, String? serverId}) =>
      TomAwsIdentityProof.create(
        now: started,
        credentials: TomAwsCredentials(
          accessKeyId: 'AKIADEMO$role',
          secretAccessKey: 'demo-secret-not-real',
          sessionToken: account,
        ),
        serverId: serverId ?? store.server,
        endpoint: sts.endpoint,
      );

  Future<({int status, Map<String, Object?> json})> call(
    String proof, {
    String op = 'key.status',
    Map<String, Object?> fields = const {},
  }) async {
    final r = await relay.send(
      'POST',
      '/v1/keys',
      body: utf8.encode(
        jsonEncode({'op': op, 'client': 'acme', 'key': _key, ...fields}),
      ),
      headers: {'authorization': 'TSM-AWS $proof'},
    );
    return (
      status: r.status,
      json: (RelayHarness.json(r.body)! as Map).cast<String, Object?>(),
    );
  }

  test('a proof of the trusted role for this server is accepted and wraps '
      'with its grant; ungranted operations stay refused', () async {
    final status = await call(proof());
    expect(status.status, 200, reason: '${status.json}');
    expect(status.json['state'], 'enabled');
    final wrapped = await call(
      proof(),
      op: 'key.wrap',
      fields: {'plaintext': base64.encode(List.filled(32, 7))},
    );
    expect(wrapped.status, 200, reason: '${wrapped.json}');
    expect(wrapped.json['version'], 1);
    final unwrap = await call(
      proof(),
      op: 'key.unwrap',
      fields: {'ciphertext': wrapped.json['ciphertext']},
    );
    expect(unwrap.status, 403);
    expect(unwrap.json['kind'], 'not_authorized');
    expect(sts.calls, 3);
  });

  test('another role, another account, a proof for another server: '
      'refused', () async {
    final otherRole = await call(proof(role: 'BILLING'));
    expect(otherRole.status, 403);
    expect(otherRole.json['kind'], 'not_authorized');
    expect((otherRole.json['details'] as Map?)?['reason'], 'trust');

    final otherAccount = await call(proof(account: '210987654321'));
    expect(otherAccount.status, 403);
    expect(otherAccount.json['kind'], 'not_authorized');
    expect(sts.calls, 2);

    // Made for another server: refused before STS is asked.
    final elsewhere = await call(proof(serverId: 'another-server'));
    expect(elsewhere.status, 403);
    expect(elsewhere.json['kind'], 'not_authorized');
    expect(sts.calls, 2);
  });

  test('two proofs signed in the same second are two requests: both '
      'accepted (their nonces differ)', () async {
    final first = proof();
    final second = proof();
    expect(first, isNot(second));
    expect((await call(first)).status, 200);
    expect((await call(second)).status, 200);
    expect(sts.calls, 2);
  });

  test('a proof presented twice is refused the second time, without '
      'reaching STS again', () async {
    final once = proof();
    expect((await call(once)).status, 200);
    final again = await call(once);
    expect(again.status, 403);
    expect(again.json['kind'], 'not_authorized');
    expect('${again.json['message']}', contains('replayed'));
    expect(sts.calls, 1);
  });

  test('STS that cannot be reached: unavailable', () async {
    final made = proof();
    await sts.close();
    final down = await call(made);
    expect(down.status, 503, reason: '${down.json}');
    expect(down.json['kind'], 'unavailable');
    expect((down.json['details'] as Map?)?['reason'], 'identity');
  });

  test('the settings: the regions and endpoints read, a plain http endpoint '
      'away from the loopback address refused', () {
    final c = TomSecretsStoreConfig.fromMaps(
      store: {
        'awsStsRegions': ['us-east-1', 'eu-central-1'],
        'awsStsEndpoints': ['https://sts.eu-central-1.amazonaws.com/'],
      },
    );
    expect(c.awsStsRegions, {'us-east-1', 'eu-central-1'});
    expect(c.awsStsEndpoints, {
      Uri.parse('https://sts.eu-central-1.amazonaws.com/'),
    });
    expect(TomSecretsStoreConfig.fromMaps(store: const {}).awsStsRegions, {
      'us-east-1',
    });
    for (final bad in [
      {
        'awsStsEndpoints': ['http://sts.example.org/'],
      },
      {
        'awsStsRegions': ['Europe'],
      },
    ]) {
      expect(
        () => TomSecretsStoreConfig.fromMaps(store: bad),
        throwsA(isA<TomSecretsRelayConfigException>()),
        reason: '$bad',
      );
    }
  });
}

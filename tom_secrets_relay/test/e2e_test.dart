// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** R4 end to end (protocol.md 6.22): a tsm server behind a
/// third-party tunnel. A stand-in plays the provider that terminates TLS:
/// it carries every byte between the device and the server and records
/// them all. A device redeems an invitation and writes its realm through
/// it, end to end to the server link key, and the stand-in sees the
/// upgrade to `/v1/e2e` and the server key, never the invitation, the
/// store API or the vault. A forged server-key statement is refused before
/// anything is sent; a request through the stream is never one from the
/// loopback address (`owner.loopbackOnly`). Demo data only.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';

/// The provider in front of the server at [port]: every connection carried
/// byte for byte, both ways recorded, as a provider that terminates TLS
/// sees them.
final class _StandIn {
  _StandIn._(this.server);

  static Future<_StandIn> start(int port) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final standIn = _StandIn._(server);
    server.listen((outside) async {
      final inside = await Socket.connect(InternetAddress.loopbackIPv4, port);
      // Why: a side that closed while bytes were on their way reports the
      // write as failed (Windows: a reset, 10054); a stand-in passes that
      // on as the end of the stream, never as the test's error.
      outside.done.ignore();
      inside.done.ignore();
      outside.listen(
        (b) {
          standIn._seen.add(b);
          inside.add(b);
        },
        onDone: inside.destroy,
        onError: (Object _) => inside.destroy(),
      );
      inside.listen(
        (b) {
          standIn._seen.add(b);
          outside.add(b);
        },
        onDone: outside.destroy,
        onError: (Object _) => outside.destroy(),
      );
    });
    return standIn;
  }

  final ServerSocket server;
  final BytesBuilder _seen = BytesBuilder();

  String get address => 'http://127.0.0.1:${server.port}';

  /// Everything carried, read as Latin-1 (every byte one character).
  String get seen => latin1.decode(_seen.toBytes());
}

void main() {
  late RelayHarness server;
  late _StandIn standIn;
  late String fingerprint;
  late TomSecretsCompositeKey owner;

  Future<Map<String, Object?>> ownerRequest(
    Map<String, Object?> request, {
    Uri? at,
  }) async {
    final env = await TomSecretsStoreService.signOwnerRequest(
      owner,
      fingerprint,
      request,
    );
    final body = utf8.encode(jsonEncode(env));
    if (at == null) {
      final r = await server.send('POST', '/v1/owner', body: body);
      return (RelayHarness.json(r.body)! as Map).cast<String, Object?>();
    }
    final client = HttpClient();
    try {
      final rq = await client.postUrl(at.replace(path: '/v1/owner'));
      rq.headers.contentType = ContentType.json;
      rq.add(body);
      final rs = await rq.close();
      return (jsonDecode(await utf8.decodeStream(rs)) as Map)
          .cast<String, Object?>();
    } finally {
      client.close(force: true);
    }
  }

  Future<void> start({bool loopbackOnly = false}) async {
    server = await RelayHarness.start(
      const TomSecretsRelayConfig(
        mode: TomSecretsRelayMode.open,
        requestsPerSecond: 1000,
        requestsPerMinute: 100000,
        requestsPerDay: 1000000,
        // Behind the provider the server's public address is the tunnel's.
        publicUrl: 'https://tsm.example.org',
      ),
      store: TomSecretsStoreConfig(
        enabled: true,
        ownerLoopbackOnly: loopbackOnly,
      ),
    );
    final identity =
        (RelayHarness.json((await server.send('GET', '/v1/identity')).body)!
                as Map)
            .cast<String, Object?>();
    fingerprint = identity['fingerprint']! as String;
    owner = (await TomSecretsServerKeys.loadOwner(
      p.join(server.storage.path, 'store', 'keys'),
    ))!;
    await ownerRequest({
      'op': 'owner.client.create',
      'client': 'acme',
      'name': 'Acme',
      'policy': {
        'maxRealms': 2,
        'storageKinds': ['local'],
      },
    });
    standIn = await _StandIn.start(server.app.port);
  }

  tearDown(() async {
    owner.dispose();
    await standIn.server.close();
    await server.stop();
  });

  test('a device redeems and writes its realm through a third-party '
      'tunnel, end to end to the server link key', () async {
    await start();
    final created = await ownerRequest({
      'op': 'owner.invite.create',
      'client': 'acme',
      'via': 'e2e',
    });
    expect(created['op'], 'owner.invitation', reason: '$created');
    final link = TomSecretsInvitationLink.parse(created['link']! as String);
    expect(link.via, TomSecretsInvitationVia.e2e);
    expect(link.address, 'https://tsm.example.org');
    expect(created['link'], startsWith('tsm-invite:e2e+https://'));
    final admission = await tomSecretsAdmitByInvitation(
      link: link,
      code: created['code']! as String,
      device: 'phone',
      platform: 'android',
      create: const TomSecretsInvitationCreate(),
      address: standIn.address,
    );
    try {
      expect(admission.client, 'acme');
      expect(
        admission.server.publicAddress.toString(),
        'e2e+https://tsm.example.org',
      );
      final realm = await tomSecretsWriteInvitedPrimary(
        admission,
        password: 'demo realm password',
      );
      expect(
        realm.locator,
        'tsm:e2e+https://tsm.example.org/acme/main/primary.kdbx',
      );
      final realms = await ownerRequest({'op': 'owner.realms'});
      expect(((realms['realms']! as List).single as Map)['vaults'], 1);
    } finally {
      await admission.server.close();
    }
    final seen = standIn.seen;
    expect(seen, contains('GET /v1/server-key'));
    expect(seen, contains('GET /v1/e2e'));
    for (final secret in [
      '/v1/invite/',
      created['invitation']! as String,
      '/v1/store/',
      'store.auth',
      'store.write',
      'primary.kdbx',
      'phone',
    ]) {
      expect(seen, isNot(contains(secret)), reason: secret);
    }
  });

  test('a forged server-key statement is refused before anything is '
      'sent', () async {
    await start();
    final created = await ownerRequest({
      'op': 'owner.invite.create',
      'client': 'acme',
      'via': 'e2e',
    });
    // A provider answering the server key with another link key under the
    // server's signature.
    final forger = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => forger.close(force: true));
    final paths = <String>[];
    forger.listen((request) async {
      paths.add(request.uri.path);
      final real = await server.send('GET', '/v1/server-key');
      final json = (RelayHarness.json(real.body)! as Map)
          .cast<String, Object?>();
      final statement = (json['serverKey']! as Map).cast<String, Object?>();
      final key = base64.decode(statement['key']! as String)..[0] ^= 1;
      json['serverKey'] = {...statement, 'key': base64.encode(key)};
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(json));
      await request.response.close();
    });
    await expectLater(
      tomSecretsAdmitByInvitation(
        link: TomSecretsInvitationLink.parse(created['link']! as String),
        code: created['code']! as String,
        device: 'phone',
        platform: 'android',
        create: const TomSecretsInvitationCreate(),
        address: 'http://127.0.0.1:${forger.port}',
      ),
      throwsA(
        isA<TomSecretsInvitationException>().having(
          (e) => e.reason,
          'reason',
          'service_impostor',
        ),
      ),
    );
    expect(paths, ['/v1/server-key']);
  });

  test('a request through the stream is not from the loopback address: '
      'owner.loopbackOnly refuses it, a request on this host passes', () async {
    await start(loopbackOnly: true);
    final proxy = await TomSecretsTunnelProxy.openE2e(
      host: standIn.address,
      server: fingerprint,
      knownAs: 'https://tsm.example.org',
    );
    addTearDown(proxy.close);
    final through = await ownerRequest({
      'op': 'owner.clients',
    }, at: proxy.address);
    expect(through['op'], 'error', reason: '$through');
    expect((through['details'] as Map)['reason'], 'owner');
    final local = await ownerRequest({'op': 'owner.clients'});
    expect(local['op'], isNot('error'), reason: '$local');
  });
}

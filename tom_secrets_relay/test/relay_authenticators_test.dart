// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The relay's credentials as `tom_core_server` request authenticators:
/// each resolves the principal and tenant before the handler, and refuses
/// what the handlers refused before with the same status, content type and
/// body; the limits that refuse without blocking are tom_core rules,
/// answered in the protocol's words. Demo data only.
library;

import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

import 'relay_harness.dart';
import 'store_harness.dart';

const _relay = TomSecretsRelayConfig(
  mode: TomSecretsRelayMode.token,
  tokens: {'team': 'demo-instance-token-0001'},
  requestsPerSecond: 1000,
  requestsPerMinute: 100000,
  requestsPerDay: 1000000,
);

Map<String, Object?> _json(List<int> body) =>
    (RelayHarness.json(body)! as Map).cast<String, Object?>();

void main() {
  late RelayHarness relay;
  late StoreHarness store;
  late StoreDevice admin;

  Future<void> started({
    TomSecretsRelayConfig config = _relay,
    TomSecretsStoreConfig storeConfig = const TomSecretsStoreConfig(
      enabled: true,
    ),
  }) async {
    relay = await RelayHarness.start(config, store: storeConfig);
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
  }

  tearDown(() => relay.stop());

  group('the store\'s credentials', () {
    setUp(started);

    test(
      'no session, a forged one: 401 session, the store\'s error object',
      () async {
        for (final headers in [
          <String, String>{},
          {'authorization': 'Tsm not-a-session-token'},
        ]) {
          final r = await relay.send(
            'POST',
            '/v1/store/ops',
            body: utf8.encode(jsonEncode({'op': 'store.head'})),
            headers: headers,
          );
          expect(r.status, 401);
          expect(r.headers.contentType?.mimeType, 'application/json');
          expect(r.headers.contentType?.charset, isNull);
          expect(_json(r.body), {
            'op': 'error',
            'kind': 'denied',
            'message': 'no session: ask for a challenge and authenticate',
            'details': {'reason': 'session'},
          });
        }
        final blob = await relay.send(
          'GET',
          '/v1/store/blobs/acme/main/${'0' * 64}',
        );
        expect(blob.status, 401);
        expect((_json(blob.body)['details']! as Map)['reason'], 'session');
      },
    );

    test(
      'a session resolves its device and its client as the tenant',
      () async {
        final s = await store.session(admin, 'acme', 'main');
        final authentication =
            await TomSecretsStoreAuthenticator(relay.app.state).authenticate(
              Request(
                'GET',
                Uri.parse(
                  'http://127.0.0.1/v1/store/blobs/acme/main/${'0' * 64}',
                ),
                headers: {'authorization': 'Tsm $s'},
              ),
              TomRequestBody(Request('GET', Uri.parse('http://127.0.0.1/'))),
            );
        final principal =
            (authentication! as TomRequestAuthenticated).principal;
        expect(principal.username, 'mbp/${admin.key.keyId}');
        expect(principal.tenant, tomSecretsTenantIdOf('acme'));
        expect(principal.aci.roles, contains(TomSecretsRelayRoles.device));
        expect(
          principal.aci.roles,
          contains(TomSecretsRelayRoles.clientAdmin),
          reason: 'the admin\'s own session',
        );
        expect(
          tomSecretsRelayProofOf(principal),
          isA<TomSecretsStoreSession>(),
        );
      },
    );

    test(
      'a signed client-admin request by a stranger: 403 not_listed',
      () async {
        final stranger = await StoreDevice.make('stranger', 9);
        final answer = await store.adminRequest(stranger, 'acme', {
          'op': 'store.realms',
        });
        expect(answer['op'], 'error');
        expect((answer['details']! as Map)['reason'], 'not_listed');
      },
    );

    test('an owner request off the loopback address with loopbackOnly: 403 '
        'owner, before anything is read', () async {
      await relay.stop();
      relay = await RelayHarness.start(
        _relay,
        store: const TomSecretsStoreConfig(
          enabled: true,
          ownerLoopbackOnly: true,
        ),
      );
      // The harness reaches the relay on the loopback: allowed.
      store = await StoreHarness.of(relay);
      expect(
        (await store.ownerRequest({'op': 'owner.clients'}))['op'],
        'owner.clientList',
      );
      final denied = await TomSecretsOwnerAuthenticator(relay.app.state)
          .authenticate(
            Request(
              'POST',
              Uri.parse('http://127.0.0.1/v1/owner'),
              body: jsonEncode({'op': 'owner.request', 'body': '{}'}),
            ),
            TomRequestBody(
              Request(
                'POST',
                Uri.parse('http://127.0.0.1/v1/owner'),
                body: jsonEncode({'op': 'owner.request', 'body': '{}'}),
              ),
            ),
          );
      final refused = denied! as TomRequestAuthenticationRefused;
      expect(refused.status, 403);
      expect(((refused.body! as Map)['details']! as Map)['reason'], 'owner');
    });

    test('a body that is no JSON: 400 malformed, the store\'s error', () async {
      final r = await relay.send(
        'POST',
        '/v1/owner',
        body: utf8.encode('not json'),
      );
      expect(r.status, 400);
      expect(_json(r.body)['kind'], 'malformed');
    });
  });

  group('the relay\'s credentials', () {
    setUp(started);
    const recipient = 'abcdefghijklmnopqrstuvwxyz234567abcdefghijklmnopqrst';

    test('a put without an instance token in token mode: 401, the relay\'s '
        'error; with the token: 201', () async {
      final put = await relay.send(
        'PUT',
        '/v1/mailbox/$recipient/item-1',
        body: utf8.encode('age-encryption.org/v1'),
        headers: {'tsm-expires': '2030-01-01T00:00:00Z'},
      );
      expect(put.status, 401);
      expect(put.headers.contentType?.charset, isNull);
      expect(_json(put.body)['error'], contains('instance token'));
      final ok = await relay.send(
        'PUT',
        '/v1/mailbox/$recipient/item-1',
        body: utf8.encode('age-encryption.org/v1'),
        headers: {
          'tsm-expires': DateTime.now()
              .toUtc()
              .add(const Duration(days: 7))
              .toIso8601String(),
          'authorization': 'Bearer demo-instance-token-0001',
        },
      );
      expect(ok.status, 201, reason: utf8.decode(ok.body));
    });

    test(
      'a mailbox read without the proof: 401; not a recipient id: 400',
      () async {
        final list = await relay.send('GET', '/v1/mailbox/$recipient');
        expect(list.status, 401);
        expect(_json(list.body)['error'], contains('recipient\'s proof'));
        final bad = await relay.send(
          'GET',
          '/v1/mailbox/NOT-A-RECIPIENT',
          headers: {'authorization': 'Bearer x'},
        );
        expect(bad.status, 400);
        expect(_json(bad.body)['error'], 'not a recipient id');
      },
    );
  });

  group('the limits that refuse without blocking', () {
    test('the eleventh nameplate an hour: 429 in the relay\'s words, the '
        'address not blocked', () async {
      await started();
      for (var i = 0; i < 10; i++) {
        expect((await relay.send('POST', '/v1/pair')).status, 200);
      }
      final r = await relay.send('POST', '/v1/pair');
      expect(r.status, 429);
      expect(_json(r.body), {
        'error': 'at most 10 nameplates per address per hour',
      });
      expect(int.parse(r.headers.value('retry-after')!), greaterThan(0));
      expect(await relay.app.state.blocks.blockedUntil('127.0.0.1'), isNull);
      expect((await relay.send('GET', '/v1/identity')).status, 200);
    });

    test('store requests per device: 429 in the store\'s words', () async {
      await started(
        storeConfig: const TomSecretsStoreConfig(
          enabled: true,
          requestsPerMinute: 4,
        ),
      );
      final s = await store.session(admin, 'acme', 'main');
      Future<({int status, Map<String, Object?> json})> head() async {
        final r = await relay.send(
          'POST',
          '/v1/store/ops',
          body: utf8.encode(
            jsonEncode({'op': 'store.head', 'client': 'acme', 'realm': 'main'}),
          ),
          headers: {'authorization': 'Tsm $s'},
        );
        return (status: r.status, json: _json(r.body));
      }

      // The device's signed realm.create in setUp counted too: one device
      // key, one budget.
      for (var i = 0; i < 3; i++) {
        expect((await head()).status, 200);
      }
      final refused = await head();
      expect(refused.status, 429);
      expect(refused.json['op'], 'error');
      expect(refused.json['kind'], 'rate_limited');
      expect(
        refused.json['message'],
        'at most 4 store requests per device per minute',
      );
      expect((refused.json['details']! as Map)['retryAfterMs'], isPositive);
      expect(await relay.app.state.blocks.blockedUntil('127.0.0.1'), isNull);
    });

    test('pairing connections count refused or not, before the relay\'s own '
        'refusal', () async {
      await started(
        config: const TomSecretsRelayConfig(
          mode: TomSecretsRelayMode.open,
          pairJoinsPerHour: 2,
          requestsPerSecond: 1000,
          requestsPerMinute: 100000,
          requestsPerDay: 1000000,
        ),
      );
      Future<int> join() async {
        final client = HttpClient();
        try {
          final request = await client.openUrl(
            'GET',
            relay.http('/v1/pair/999abcd'),
          );
          request.headers
            ..set('upgrade', 'websocket')
            ..set('connection', 'Upgrade')
            ..set('sec-websocket-version', '13')
            ..set('sec-websocket-key', 'dGhlIHNhbXBsZSBub25jZQ==');
          final response = await request.close();
          await response.drain<void>();
          return response.statusCode;
        } finally {
          client.close(force: true);
        }
      }

      // An unknown nameplate is refused (404), and counted.
      expect(await join(), 404);
      expect(await join(), 404);
      expect(await join(), 429);
      expect(await relay.app.state.blocks.blockedUntil('127.0.0.1'), isNull);
    });
  });
}

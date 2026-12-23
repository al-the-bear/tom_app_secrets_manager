// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The tenant key service's state (protocol.md 6.33): an OIDC
/// issuer's discovery checked once against a local server (taken, another
/// issuer named, no key set, no answer, no https), and the clients offered
/// (the server vaults' first, the added ones after, each once). Demo data
/// only.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';

void main() {
  group('the issuer check', () {
    late HttpServer server;
    late Map<String, Object?> Function(String issuer) discovery;
    var status = 200;

    setUp(() async {
      status = 200;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        final issuer = 'http://127.0.0.1:${server.port}';
        r.response.statusCode =
            r.uri.path == '/.well-known/openid-configuration' ? status : 404;
        r.response.write(jsonEncode(discovery(issuer)));
        await r.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    String issuer() => 'http://127.0.0.1:${server.port}';

    Future<String?> refusal(String issuer) async {
      try {
        await tomSecretsCheckOidcIssuer(issuer);
        return null;
      } on TomSecretsOidcIssuerRefused catch (e) {
        return e.code;
      }
    }

    test('taken when the discovery names the issuer and a key set', () async {
      discovery = (i) => {'issuer': i, 'jwks_uri': '$i/keys'};
      expect(await refusal(issuer()), isNull);
      expect(await refusal('${issuer()}/'), isNull);
    });

    test('refused: another issuer, no key set, no discovery', () async {
      discovery = (i) => {
        'issuer': 'https://other.example.org',
        'jwks_uri': 'x',
      };
      expect(await refusal(issuer()), 'otherIssuer');
      discovery = (i) => {'issuer': i};
      expect(await refusal(issuer()), 'notOidc');
      status = 404;
      expect(await refusal(issuer()), 'notOidc');
    });

    test('refused: no answer, no https away from this machine', () async {
      final port = server.port;
      await server.close(force: true);
      expect(await refusal('http://127.0.0.1:$port'), 'unreachable');
      expect(await refusal('http://oidc.example.org'), 'address');
      expect(await refusal('oidc.example.org'), 'address');
    });
  });

  test('the clients: the server vaults\' first, then the added ones, each '
      'once; only an added one is forgotten', () async {
    final key = base64.encode(List.filled(64, 3));
    final preferences = TomSecretsMemoryPreferences();
    final keys = TomSecretsTenantKeys(
      connection: TomSecretsServiceConnection(FakeHost(FakeService([]))),
      preferences: preferences,
      vaultLocators: () => [
        (locator: 'github:al-the-bear/demo/team.kdbx', serverIdentity: null),
        (
          locator: 'tsm:https://tsm.example.org/acme/main/a.kdbx',
          serverIdentity: key,
        ),
        (
          locator: 'tsm:https://tsm.example.org/acme/other/b.kdbx',
          serverIdentity: key,
        ),
      ],
      checkIssuer: (_) async {},
    );
    addTearDown(keys.dispose);
    expect(keys.clients.map((c) => c.id), ['https://tsm.example.org/acme']);
    expect(keys.clients.single.fromVaults, isTrue);
    expect(keys.clients.single.words, tomSecretsIdentityWordsOf(key));
    const added = TomSecretsTenantClient(
      address: 'https://tsm.example.org',
      client: 'acme',
      identity: 'x',
      words: 'w',
    );
    const beta = TomSecretsTenantClient(
      address: 'https://tsm2.example.org',
      client: 'beta',
      identity: 'y',
      words: 'v',
    );
    await keys.add(added);
    await keys.add(beta);
    expect(keys.clients.map((c) => c.id), [
      'https://tsm.example.org/acme',
      'https://tsm2.example.org/beta',
    ]);
    await keys.forget(beta);
    expect(keys.clients, hasLength(1));
    expect(tomSecretsIsTenantKeyPath('main/uam/tenant-key'), isTrue);
    expect(tomSecretsIsTenantKeyPath('main/uam'), isFalse);
    expect(tomSecretsIsTenantKeyPath('Main/uam/k'), isFalse);
  });
}

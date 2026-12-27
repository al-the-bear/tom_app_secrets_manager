// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Joining a tsm server by invitation on the phone (protocol.md 6.19),
/// through its engine against the real tsm server (`tom_secrets_relay`,
/// started from the checkout `TSM_RELAY_DIR` names; without it the server
/// tests are skipped): the owner invites a client by the server's command
/// line; the phone checks the server's words, a wrong code says the tries
/// left, the right one admits it, its first realm is made on the server,
/// the primary written under the master password set on the phone and the
/// realm unlocked; after a restart the realm opens with the record kept in
/// its keychain. Demo data only.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_mobile/tom_secrets_mobile.dart';
import 'package:tom_secrets_service/tom_secrets_service.dart'
    show TomSecretsAdminException, TomSecretsPinKdf;
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show TomSecretsMemoryPreferences, TomSecretsPreferences;

import 'support/demo_vaults.dart';
import 'support/tsm_server.dart';

void main() {
  late FakeGitHubServer github;
  late TomInMemorySecretStore keychain;
  late TomSecretsMemoryPreferences preferences;

  TomSecretsMobileEngine engineOf({
    required String primaryLocator,
    required String device,
    required TomSecretsPreferences preferences,
    required TomSecretStore keychain,
  }) => TomSecretsMobileEngine(
    primaryLocator: primaryLocator,
    device: device,
    platform: 'android',
    keychain: keychain,
    preferences: preferences,
    httpClient: github.client,
    githubBaseUrl: FakeGitHubServer.baseUrl,
    quickUnlockKdf: const TomSecretsPinKdf(memoryKiB: 256, iterations: 1),
  );

  Future<TomSecretsMobileReceived> noPairing({
    String? address,
    int? port,
    TomSecretsRelayId? relay,
    String? relayToken,
    required TomSecretsPairingCode code,
    required String device,
  }) => throw UnimplementedError();

  TomSecretsMobileRealms realmsOf() => TomSecretsMobileRealms(
    primary: engineOf(
      primaryLocator: demoPrimary,
      device: 'demo-phone',
      preferences: preferences,
      keychain: keychain,
    ),
    preferences: preferences,
    keychain: keychain,
    platform: 'android',
    build: engineOf,
    receive: noPairing,
  );

  TypeMatcher<TomSecretsAdminException> refused(
    String kind, [
    String? reason,
  ]) => isA<TomSecretsAdminException>()
      .having((e) => e.kind, 'kind', kind)
      .having((e) => e.details['reason'], 'reason', reason ?? anything);

  setUp(() async {
    github = FakeGitHubServer();
    final demo = DemoVaults(github);
    await demo.seed();
    keychain = TomInMemorySecretStore();
    await demo.fillKeychain(keychain);
    preferences = TomSecretsMemoryPreferences();
  });

  test(
    'invited by the owner: the words first, a wrong code with the tries '
    'left, the right one joins and the realm opens; again after a restart',
    skip: tsmRelayDir == null ? 'TSM_RELAY_DIR names no relay checkout' : null,
    timeout: const Timeout(Duration(minutes: 4)),
    () async {
      // flutter_test answers every HttpClient request with 400; this test
      // talks to the server on loopback.
      HttpOverrides.global = null;
      final server = await TsmTestServer.start(public: true);
      addTearDown(server.stop);
      await server.createOpenClient('acme');
      final invitation = await server.createInvitation('acme');
      final realms = realmsOf();
      await realms.request('unlock', {'password': demoPassword});

      // The server's words, checked against the link; nothing redeemed.
      // The server is reached at its loopback address, not at the public
      // URL its links name (as on a VPN).
      final checked = await realms.requestSealed(
        'invite.server',
        fields: {'address': server.address},
        sealed: {'link': utf8.encode(invitation.link)},
      );
      expect(checked['server'], TsmTestServer.publicUrl);
      expect(
        '${checked['words']}'.split(RegExp('[- ]')),
        hasLength(greaterThanOrEqualTo(4)),
      );

      Future<Map<String, Object?>> redeem(String code) => realms.requestSealed(
        'invite.redeem',
        fields: {
          'name': 'acme',
          'address': server.address,
          'create': {'storage': 'local'},
        },
        sealed: {
          'link': utf8.encode(invitation.link),
          'code': utf8.encode(code),
          'password': utf8.encode('acme-demo-pw'),
        },
      );

      // A wrong code: refused with the tries left, nothing added.
      final wrong =
          invitation.code.replaceAll(RegExp('[0-9]'), '0') == invitation.code
          ? '1111 1111'
          : invitation.code.replaceAll(RegExp('[0-9]'), '0');
      await expectLater(
        redeem(wrong),
        throwsA(
          refused(
            'denied',
            'code',
          ).having((e) => e.details['left'], 'left', isA<int>()),
        ),
      );
      expect(realms.realms, isEmpty);

      final joined = await redeem(invitation.code);
      expect(joined['realm'], 'acme');
      expect(joined['client'], 'acme');
      final acme = ((await realms.request('realm.list'))['realms']! as List)
          .cast<Map>()
          .firstWhere((r) => r['name'] == 'acme');
      expect(acme['kind'], 'tsm');
      expect(acme['locked'], isFalse);
      expect(
        '${acme['locator']}',
        startsWith('tsm:${TsmTestServer.publicUrl}/acme/'),
      );
      // The phone holds the client admin's key: the client's policy reads.
      final listed = await realms.request('serverRealm.list', {
        'server': TsmTestServer.publicUrl,
        'client': 'acme',
      });
      expect((listed['policy']! as Map)['maxRealms'], 2);
      // A used invitation says so.
      await expectLater(
        realms.requestSealed(
          'invite.redeem',
          fields: {'name': 'again', 'address': server.address},
          sealed: {
            'link': utf8.encode(invitation.link),
            'code': utf8.encode(invitation.code),
            'password': utf8.encode('again-demo-pw'),
          },
        ),
        throwsA(refused('denied')),
      );
      await realms.close();

      // After a restart the realm opens with its own record.
      final again = realmsOf();
      addTearDown(again.close);
      await again.request('unlock', {
        'realm': 'acme',
        'password': 'acme-demo-pw',
      });
      expect(again.realms['acme']!.isLocked, isFalse);
    },
  );
}

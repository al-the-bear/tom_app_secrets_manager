// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The phone's realms in its layouts (protocol.md 6.15), against a fake
/// GitHub: the top bar's realm button adds a realm by pairing (the giver's
/// name proposed), the realm sheet switches realms and opens the All realms
/// view (every unlocked realm's entries, the realm on every row), the
/// Unlock screen's strip unlocks a locked realm on its own, and on a tablet
/// the rail carries the switcher. Demo data only.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_storage/settings.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_mobile/tom_secrets_mobile.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/demo_vaults.dart';
import 'support/finders.dart';
import 'support/scope.dart';

const _workRepo = 'al-the-bear/work-vaults';
const _workPrimary = 'github:$_workRepo/primary.kdbx';
const _workPassword = 'work-demo-pw';

void main() {
  late FakeGitHubServer server;
  late DemoVaults demo;
  late TomInMemorySecretStore keychain;
  late TomSecretsMemoryPreferences preferences;
  late TomSecretsPairingPeerKeys giverKeys;

  setUpAll(() async {
    final giver = TomSecretsTrust.create('mbp');
    giverKeys = TomSecretsPairingPeerKeys(
      linkKey: (await giver.linkKey()).publicKey,
      realmName: 'work',
    );
  });

  setUp(() async {
    server = FakeGitHubServer();
    demo = DemoVaults(server);
    await demo.seed();
    server.repo(_workRepo);
    await demo.put(
      _workPrimary,
      DemoVaults.vault(
        'primary',
        Credentials(ProtectedValue.fromString(_workPassword)),
        {'Deploy': 'demo-deploy'},
      ),
    );
    keychain = TomInMemorySecretStore();
    await demo.fillKeychain(keychain);
    preferences = TomSecretsMemoryPreferences();
    // Set up already (by pairing earlier).
    await preferences.write(TomSecretsMobileKeys.primary, demoPrimary);
    await preferences.write(TomSecretsMobileKeys.device, 'demo-phone');
  });

  Future<TomSecretsMobileReceived> receive({
    String? address,
    int? port,
    TomSecretsRelayId? relay,
    String? relayToken,
    required TomSecretsPairingCode code,
    required String device,
  }) async => (
    giver: 'mbp',
    bundle: TomSecretsPairingBundle(
      vaults: const [
        TomSecretsPairingVault(
          name: 'primary',
          locator: _workPrimary,
          primary: true,
        ),
      ],
      giverKeys: giverKeys,
      tokens: const [
        TomSecretsPairingToken(repository: _workRepo, token: 'work-token'),
      ],
    ),
    ownTokens: const <String, String>{},
    slotSecret: null,
    serverRealm: null,
  );

  Widget app() => inPackage(
    () => TomSecretsMobileApp(
      profileExpiry: () async => null,
      preferences: preferences,
      keychain: keychain,
      platform: 'ios',
      httpClient: server.client,
      githubBaseUrl: FakeGitHubServer.baseUrl,
      receive: receive,
      ownAddresses: () async => [InternetAddress('10.8.0.6')],
    ),
  );

  Future<void> wait(WidgetTester tester, [int rounds = 4]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> until(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 80 && finder.evaluate().isEmpty; i++) {
      await wait(tester, 1);
    }
    expect(finder, findsWidgets);
  }

  void size(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> unlock(WidgetTester tester, String password) async {
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      password,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 14);
  }

  Future<void> addWork(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('tsm-realm-button')));
    await tester.pumpAndSettle();
    // A phone adds a realm by pairing or an invitation, never a new or
    // existing primary; the dialog speaks in words (built in
    // tom_secrets_ui's own scope).
    expect(find.byKey(const Key('tsm-realm-add-create')), findsNothing);
    expect(find.text('Add a realm'), findsOneWidget);
    expect(find.text('I have an invitation'), findsOneWidget);
    expect(find.textContaining('realms.add.'), findsNothing);
    final invitation = TomSecretsPairingInvitation(
      addresses: const ['10.8.0.7'],
      port: 47900,
      code: TomSecretsPairingCode.generate(),
      realm: 'work',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-realm-add-pairing')),
      invitation.text,
    );
    await tester.pump();
    await tester.pump();
    expect(
      tester
          .widget<TextField>(
            inner<TextField>(find.byKey(const Key('tsm-realm-add-name'))),
          )
          .controller!
          .text,
      'work',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-realm-add-password')),
      _workPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-realm-add-go')));
    await until(tester, find.byKey(const Key('tsm-realm-add-done')));
    await tester.tap(find.byKey(const Key('tsm-realm-add-close')));
    await wait(tester, 10);
  }

  testWidgets('a phone: a realm added by pairing; the sheet switches realms '
      'and opens the All realms view; a locked realm unlocks on its own from '
      'the Unlock screen\'s strip', (tester) async {
    size(tester, const Size(400, 860));
    await tester.pumpWidget(app());
    await wait(tester, 2);
    await unlock(tester, demoPassword);
    await until(tester, find.byKey(const Key('tsm-realm-button')));
    await addWork(tester);
    // Worked in after the pairing: its one vault, not the phone's own.
    await until(tester, find.byKey(const Key('tsm-mobile-vault-primary')));
    expect(find.byKey(const Key('tsm-mobile-vault-team')), findsNothing);

    // The sheet lists both realms; All realms shows every row's realm.
    await tester.tap(find.byKey(const Key('tsm-realm-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tsm-realm-sheet-default')), findsOneWidget);
    expect(find.byKey(const Key('tsm-realm-sheet-work')), findsOneWidget);
    // The sheet's texts are read under tom_secrets_ui's mount.
    expect(find.text('Realms'), findsOneWidget);
    expect(find.text('Add a realm…'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-realm-sheet-all')));
    await wait(tester, 10);
    expect(find.byKey(const Key('tsm-all-realms')), findsOneWidget);
    expect(find.text('All realms'), findsWidgets);
    await until(tester, find.text('Main'));
    expect(find.text('Deploy'), findsOneWidget);
    expect(find.byKey(const Key('tsm-realm-label-work')), findsWidgets);
    expect(find.byKey(const Key('tsm-realm-label-default')), findsWidgets);

    // A lock locks every realm; the strip unlocks the work realm alone.
    await tester.tap(find.byKey(const Key('tsm-mobile-lock')));
    await wait(tester, 6);
    await until(tester, find.byKey(const Key('tsm-realm-strip')));
    await tester.tap(find.byKey(const Key('tsm-realm-strip-work')));
    await wait(tester, 4);
    expect(find.textContaining('Unlock the realm work'), findsOneWidget);
    await unlock(tester, _workPassword);
    await until(tester, find.byKey(const Key('tsm-mobile-vault-primary')));
    expect(find.byKey(const Key('tsm-mobile-vault-team')), findsNothing);
  });

  testWidgets('a tablet: the rail carries the realms', (tester) async {
    size(tester, const Size(800, 1100));
    await tester.pumpWidget(app());
    await wait(tester, 2);
    await unlock(tester, demoPassword);
    await until(tester, find.byKey(const Key('tsm-realm-button')));
    await addWork(tester);
    await until(tester, find.byKey(const Key('tsm-realm-switcher')));
    expect(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.byKey(const Key('tsm-realm-work')),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-realm-default')));
    await wait(tester, 10);
    await until(tester, find.text('Main'));
  });
}

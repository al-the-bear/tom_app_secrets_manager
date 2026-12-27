// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// "Serve through a tsm server…" in a realm's menu (protocol.md 6.20),
/// against the fake service: a repository not yet adopted offered with the
/// servers this device is a client admin of; adopted, with parallel access
/// while a device still writes it directly and each device's state; this
/// device through the server and back; server only with the devices whose
/// GitHub access to revoke; a migration that states what is left behind
/// before it moves. The service against the real server is its
/// `tsm_adoption_test.dart`. Demo data only.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

const _repository = 'al-the-bear/demo-vaults';
const _key = 'al-the-bear-demo-vaults';

final class _Clipboard implements TomClipboardPort {
  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async =>
      TomClipboardReceipt(text);

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

void main() {
  late FakeService service;

  setUp(() async {
    service = FakeService(await demoStores());
    // A realm of the client acme on tsm.example.org: this device is its
    // client admin.
    service.addRealm(
      'acme',
      FakeService(await demoStores(), locked: false),
      kind: 'tsm',
    );
  });

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.tap(find.byKey(Key(key)));
    await wait(tester, 4);
  }

  /// The app unlocked, the default realm's menu, "Serve through a tsm
  /// server…".
  Future<void> opened(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1700, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      inScopePath(
        'tom_secrets_ui',
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: FakeHost(service),
            preferences: TomSecretsMemoryPreferences(),
            clipboard: _Clipboard(),
            pairingAddresses: () async => [InternetAddress.loopbackIPv4],
            pairingAllowsLoopback: true,
          ),
        ),
      ),
    );
    await wait(tester, 1);
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
    await tester.longPress(find.byKey(const Key('tsm-realm-default')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-realm-menu-serve')));
    await wait(tester, 4);
  }

  Future<void> adopt(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const Key('tsm-serve-token')),
      'github_pat_demo',
    );
    await tester.pump();
    await tap(tester, 'tsm-serve-adopt');
  }

  testWidgets('not yet adopted: the repository and the server offered; '
      'adopted with parallel access and each device\'s state; this device '
      'through the server and back; server only with the GitHub access to '
      'revoke', (tester) async {
    await opened(tester);
    expect(
      service.requests.lastWhere(
        (r) => r['op'] == 'serverRealm.adopted',
      )['realm'],
      'default',
    );
    // Not yet adopted: the repository and the server chosen already.
    expect(find.byKey(Key('tsm-serve-repository-$_key')), findsOneWidget);
    expect(find.text('On tsm.example.org (acme)'), findsOneWidget);
    expect(find.byKey(Key('tsm-serve-realm-$_key')), findsNothing);
    await adopt(tester);
    final adopt0 = service.requests.lastWhere(
      (r) => r['op'] == 'serverRealm.adopt',
    );
    expect(adopt0['server'], 'https://tsm.example.org');
    expect(adopt0['client'], 'acme');
    expect(adopt0['repository'], _repository);
    expect(adopt0['realm'], 'demo-vaults');
    expect(adopt0['token'], 'github_pat_demo');
    expect(adopt0['deviceRealm'], 'default');
    expect(find.textContaining('is adopted by tsm.example.org'), findsOne);

    // Adopted, every device still direct: parallel access, the states.
    expect(find.byKey(Key('tsm-serve-parallel-$_key')), findsOneWidget);
    expect(
      find.text('demo-host (this device): directly on GitHub'),
      findsOneWidget,
    );
    expect(find.text('bomber: directly on GitHub'), findsOneWidget);
    expect(find.text('demo-phone: not reported yet'), findsOneWidget);
    // Server only waits until this device uses the server.
    expect(find.byKey(Key('tsm-serve-server-only-$_key-button')), findsNothing);

    // This device through the server, then directly again, then back.
    await tap(tester, 'tsm-serve-use-$_key');
    expect(
      find.text('demo-host (this device): through the server'),
      findsOneWidget,
    );
    expect(find.byKey(Key('tsm-serve-parallel-$_key')), findsOneWidget);
    await tap(tester, 'tsm-serve-direct-$_key');
    expect(
      service.requests.lastWhere(
        (r) => r['op'] == 'serverRealm.useServer',
      )['on'],
      isFalse,
    );
    expect(
      find.text('demo-host (this device): directly on GitHub'),
      findsOneWidget,
    );
    await tap(tester, 'tsm-serve-use-$_key');

    // Server only: confirmed, then the devices to revoke on GitHub.
    await tap(tester, 'tsm-serve-server-only-$_key-button');
    expect(find.textContaining('Make it server-only?'), findsOneWidget);
    await tap(tester, 'tsm-serve-server-only-go-$_key');
    expect(
      service.requests.lastWhere(
        (r) => r['op'] == 'serverRealm.serverOnly',
      )['on'],
      isTrue,
    );
    expect(find.byKey(Key('tsm-serve-server-only-$_key')), findsOneWidget);
    expect(find.byKey(Key('tsm-serve-parallel-$_key')), findsNothing);
    expect(find.byKey(Key('tsm-serve-revoke-$_key')), findsOneWidget);
    expect(
      find.text(
        'demo-host: its GitHub App sign-in (revoke the app\'s authorization)',
      ),
      findsOneWidget,
    );
    expect(
      find.text('bomber: its fine-grained token (expires 2027-03-01)'),
      findsOneWidget,
    );
    expect(find.text('demo-phone: its GitHub access'), findsOneWidget);
    expect(find.text('bomber: through the server'), findsOneWidget);
    expect(find.byKey(Key('tsm-serve-direct-$_key')), findsNothing);
  });

  testWidgets('moved to another storage kind: what is left behind stated '
      'first, then moved', (tester) async {
    await opened(tester);
    await adopt(tester);
    await tap(tester, 'tsm-serve-migrate-$_key');
    // Onto the server (local), the GitHub history left behind.
    await tap(tester, 'tsm-serve-loss-check-$_key');
    final dry = service.requests.lastWhere(
      (r) => r['op'] == 'serverRealm.migrate',
    );
    expect(dry['dryRun'], isTrue);
    expect(dry['storage'], 'local');
    expect(dry['realm'], 'demo-vaults');
    expect(dry['deviceRealm'], 'default');
    expect(
      find.textContaining(
        'The GitHub history of 42 commits stays in the repository',
      ),
      findsOneWidget,
    );
    expect(service.adopted.single['storage'], 'github');
    await tap(tester, 'tsm-serve-migrate-go-$_key');
    final moved = service.requests.lastWhere(
      (r) => r['op'] == 'serverRealm.migrate',
    );
    expect(moved.containsKey('dryRun'), isFalse);
    expect(service.adopted.single['storage'], 'local');
    expect(find.text('Moved onto the server.'), findsOneWidget);

    // Back into a GitHub repository: the server's kept versions stated.
    service.migrationLoss = {'versions': 3};
    await tap(tester, 'tsm-serve-migrate-$_key');
    await tap(tester, 'tsm-serve-migrate-$_key-github');
    await tester.enterText(
      find.byKey(Key('tsm-serve-migrate-$_key-repository')),
      'acme-demo/moved',
    );
    await tester.enterText(
      find.byKey(Key('tsm-serve-migrate-$_key-token')),
      'github_pat_demo',
    );
    await tester.pump();
    await tap(tester, 'tsm-serve-loss-check-$_key');
    expect(
      find.textContaining('The 3 older versions kept on the server'),
      findsOneWidget,
    );
    await tap(tester, 'tsm-serve-migrate-go-$_key');
    final back = service.requests.lastWhere(
      (r) => r['op'] == 'serverRealm.migrate',
    );
    expect(back['storage'], 'github');
    expect(back['repository'], 'acme-demo/moved');
    expect(back['token'], 'github_pat_demo');
    expect(service.adopted.single['storage'], 'github');
    expect(find.text('Moved into acme-demo/moved on GitHub.'), findsOneWidget);
  });

  testWidgets('a realm whose device is a client admin of no server: told to '
      'join one first', (tester) async {
    service.realms.clear();
    service.realmKinds.clear();
    service.addRealm('work', FakeService(await demoStores(), locked: false));
    await opened(tester);
    expect(find.byKey(const Key('tsm-serve-no-server')), findsOneWidget);
    expect(find.byKey(const Key('tsm-serve-adopt')), findsNothing);
  });
}

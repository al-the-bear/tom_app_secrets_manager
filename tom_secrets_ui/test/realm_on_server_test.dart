// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// "Add a realm › On *server*" in the desktop app (protocol.md 6.15, 6.18),
/// against the fake service holding a realm on a tsm server: the chip of
/// that server and client, the client's policy read first ("1 of 3 realms
/// used"), a further realm made there (in a GitHub repository with its
/// token) as the client's admin and the emergency sheet offered; a client
/// at its limit offers nothing to fill; a refusal names the policy. The
/// service against the real server is its `realm_requests_test.dart`. Demo
/// data only.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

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
    // A realm of the client acme on tsm.example.org, joined by invitation.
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

  Future<void> type(WidgetTester tester, String key, String text) async {
    await tester.enterText(find.byKey(Key(key)), text);
    await tester.pump();
  }

  /// The app unlocked, "Add a realm" open, "On tsm.example.org (acme)"
  /// chosen.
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
    await type(tester, 'tsm-unlock-passphrase', demoPassword);
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
    await tester.tap(find.byKey(const Key('tsm-realm-add')));
    await tester.pumpAndSettle();
    expect(find.text('On tsm.example.org (acme)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-realm-add-on-acme')));
    await wait(tester, 3);
  }

  Future<void> fill(WidgetTester tester) async {
    await type(tester, 'tsm-realm-add-name', 'team');
    await type(tester, 'tsm-realm-add-password', 'team-demo-pw');
    await type(tester, 'tsm-realm-add-again', 'team-demo-pw');
  }

  testWidgets('the limit shown first; a realm made in a GitHub repository on '
      'the server; the emergency sheet offered', (tester) async {
    await opened(tester);
    final listed = service.requests.lastWhere(
      (r) => r['op'] == 'serverRealm.list',
    );
    expect(listed['server'], 'https://tsm.example.org');
    expect(listed['client'], 'acme');
    expect(find.textContaining('1 of 3 realms used by acme.'), findsOneWidget);
    expect(
      find.textContaining('on the server or in a GitHub repository'),
      findsOneWidget,
    );
    await fill(tester);
    await tester.tap(find.byKey(const Key('tsm-realm-add-storage-github')));
    await tester.pumpAndSettle();
    await type(tester, 'tsm-realm-add-repository', 'acme-demo/vaults');
    await type(tester, 'tsm-realm-add-token', 'github_pat_demo');
    await tester.tap(find.byKey(const Key('tsm-realm-add-go')));
    await wait(tester, 8);
    final create = service.requests.lastWhere((r) => r['op'] == 'realm.create');
    expect(create['server'], {
      'address': 'https://tsm.example.org',
      'client': 'acme',
    });
    expect(create['realm'], 'team');
    expect(create['storage'], 'github');
    expect(create['repository'], 'acme-demo/vaults');
    expect(create['token'], '(sealed)');
    expect(create['password'], '(sealed)');
    expect(
      find.textContaining('The realm team is made on tsm.example.org'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('tsm-realm-add-sheet')), findsOneWidget);
    expect(service.realms.containsKey('team'), isTrue);
  });

  testWidgets('a client at its limit: said, nothing to fill', (tester) async {
    service.serverPolicy = {
      'maxRealms': 1,
      'storageKinds': ['local'],
    };
    await opened(tester);
    expect(
      find.textContaining('The client acme uses all 1 of its realms'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('tsm-realm-add-name')), findsNothing);
    expect(find.byKey(const Key('tsm-realm-add-storage-github')), findsNothing);
  });

  testWidgets('a refusal of the server names the policy', (tester) async {
    service.serverPolicy = {
      'maxRealms': 2,
      'storageKinds': ['local'],
    };
    await opened(tester);
    expect(find.textContaining('1 of 2 realms used'), findsOneWidget);
    // Another device made the second realm meanwhile.
    service.serverRealms.add('other');
    await fill(tester);
    await tester.tap(find.byKey(const Key('tsm-realm-add-go')));
    await wait(tester, 6);
    expect(
      find.text("The client's policy does not allow it: at most 2 realms"),
      findsOneWidget,
    );
    expect(service.realms.containsKey('team'), isFalse);
  });
}
